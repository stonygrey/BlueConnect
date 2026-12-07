// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Diagnostics;
using System.Reactive.Linq;

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.Shared.Services;
using StonyGrey.McuMgr;

using Zaffre.Services.Abstractions;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;

namespace Zaffre.Services;

/// <summary>
/// Runs the connection test loop: connect, send MCUmgr's <c>os echo</c>,
/// end the session, wait a random interval, repeat. Publishes cumulative results
/// as a stream of <see cref="ConnectionTestState"/>. The firmware runs the
/// <c>McuMgr</c> command only in the high tier, so the test needs the high
/// tier registration.
/// </summary>
public class DiagnosticsService : ObservableService<ConnectionTestState>, IDiagnosticsService
{
    private readonly IScanner _scanner;
    private readonly BlueConnectOptions _options;
    private readonly object _mutateLock = new();

    private CancellationTokenSource? _cts;
    private Task? _loop;
    private IDisposable? _ticker;
    private long _totalConnectTicks;
    private int _connectSamples;

    private readonly ILogger<DiagnosticsService> _logger;
    private readonly INoiseCredentialService _noiseCredentialService;
    private readonly ISessionService _sessions;

    public DiagnosticsService(IScanner scanner, INoiseCredentialService noiseCredentialService, ISessionService sessions, IOptions<BlueConnectOptions> options, ILogger<DiagnosticsService> logger)
        : base(new ConnectionTestState())
    {
        _scanner = scanner;
        _noiseCredentialService = noiseCredentialService;
        _sessions = sessions;
        _options = options.Value;
        _logger = logger;
    }

    public async Task StartConnectTest(IAdvertisement ad, CancellationToken cancellationToken = default)
    {
        if (!_noiseCredentialService.State.For(ad.Id, RegistrationRole.High).IsRegistered)
        {
            throw new InvalidOperationException("The soak test needs the high tier registration.");
        }

        await StopConnectTest(cancellationToken).ConfigureAwait(false);

        // Each cycle of the test connects and disconnects, and the device
        // accepts one central, so a session held open is closed first.
        await _sessions.Close(cancellationToken).ConfigureAwait(false);

        _totalConnectTicks = 0;
        _connectSamples = 0;
        _cts = new CancellationTokenSource();
        Publish(new ConnectionTestState(
            DeviceName: ad.LocalName,
            StartTime: DateTime.Now,
            IsRunning: true));

        // Tick ElapsedTime once a second so the view updates between cycles.
        _ticker = Observable
            .Interval(TimeSpan.FromSeconds(1))
            .Subscribe(_ => Mutate(s => s with { ElapsedTime = DateTime.Now - s.StartTime }));

        _loop = Task.Run(() => RunLoop(ad, _cts.Token), CancellationToken.None);
    }

    public async Task StopConnectTest(CancellationToken cancellationToken = default)
    {
        var loop = _loop;
        if (_cts is { } cts)
        {
            await cts.CancelAsync().ConfigureAwait(false);
        }

        if (loop is not null)
        {
            await loop.WaitAsync(cancellationToken).ConfigureAwait(false);
        }

        _ticker?.Dispose();
        _ticker = null;
        _cts?.Dispose();
        _cts = null;
        _loop = null;
    }

    /// <summary>Awaits the test loop, so "disposed" means "no cycle still touching the radio".</summary>
    protected override async ValueTask DisposeAsyncCore()
    {
        try
        {
            await StopConnectTest().ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            // Disposal must not throw.
            _logger.Here().LogWarning(ex, "Stopping the test loop during disposal failed.");
        }

        ReleaseResources();
    }

    /// <summary>The sync path cancels without awaiting the loop. Prefer <see cref="DisposeAsync"/>.</summary>
    protected override void Dispose(bool disposing)
    {
        if (!disposing || IsDisposed)
        {
            return;
        }

        _cts?.Cancel();
        ReleaseResources();
    }

    protected override void DisposeCore()
    {
        _ticker?.Dispose();
        _cts?.Dispose();
    }

    private async Task RunLoop(IAdvertisement ad, CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            await RunCycle(ad, ct).ConfigureAwait(false);

            if (ct.IsCancellationRequested)
            {
                break;
            }

            try
            {
                await Task.Delay(NextCycleDelay(), ct).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                break;
            }
        }

        Mutate(s => s with { IsRunning = false, ElapsedTime = DateTime.Now - s.StartTime });
    }

    private async Task RunCycle(IAdvertisement ad, CancellationToken ct)
    {
        ISecurePeripheral? peripheral = null;
        var started = DateTime.Now;
        TimeSpan? connectTime = null;

        // Null until the cycle has an outcome. It is still null when Stop
        // cancels the cycle before its command returns, and such a cycle
        // gets no sample.
        SoakResult? result = null;
        try
        {
            var security = await _noiseCredentialService.GetLinkSecurity(ad.Id, RegistrationRole.High, ct).ConfigureAwait(false);
            peripheral = _scanner.CreateSecurePeripheral(ad, _options, _logger, security);

            var stopwatch = Stopwatch.StartNew();
            await peripheral.Peripheral.Connect(ct).ConfigureAwait(false);
            connectTime = stopwatch.Elapsed;
            RecordConnectTime(connectTime.Value);

            try
            {
                await IssueCommand(peripheral, ct).ConfigureAwait(false);
                result = SoakResult.Passed;
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                return;
            }
            catch (Exception ex)
            {
                _logger.Here().LogWarning(ex, "Command failed against '{Device}'.", ad.LocalName);
                Mutate(s => s with { CommandFailures = s.CommandFailures + 1 });
                result = SoakResult.CommandFailed;
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            _logger.Here().LogWarning(ex, "Connection cycle failed against '{Device}'.", ad.LocalName);
            Mutate(s => s with { ConnectionFailures = s.ConnectionFailures + 1 });
            result = SoakResult.ConnectionFailed;
        }
        finally
        {
            if (peripheral is not null)
            {
                // Ends the session, and disposes the underlying peripheral.
                await peripheral.DisposeAsync().ConfigureAwait(false);
            }

            Mutate(s => s with
            {
                TestCount = s.TestCount + 1,
                ElapsedTime = DateTime.Now - s.StartTime,
                Samples = result is { } outcome
                    ? s.Samples.Add(new SoakSample(s.Samples.Count + 1, started, connectTime, outcome))
                    : s.Samples,
            });
        }
    }

    private async Task IssueCommand(ISecurePeripheral peripheral, CancellationToken ct)
    {
        // SecurePeripheral applies CommandTimeoutSeconds to the McuMgr
        // command. MCUmgr's os echo carries a CBOR text string, so the text
        // is printable ASCII, and its 1536 characters span several segments.
        var text = string.Create(1536, 0, (chars, _) =>
        {
            for (var i = 0; i < chars.Length; i++)
            {
                chars[i] = (char)Random.Shared.Next(' ', '~' + 1);
            }
        });

        var client = new McuMgrClient(new SessionTransport(peripheral));
        var echoed = await client.Os.Echo(text, ct).ConfigureAwait(false);

        if (echoed != text)
        {
            throw new InvalidOperationException("The echoed text does not match the text sent.");
        }
    }

    /// <summary>
    /// Sends MCUmgr frames through the cycle's connected session, in
    /// <c>McuMgr</c> commands. The cycle opens and closes the session itself,
    /// so that it can time the connection, and this transport does neither.
    /// </summary>
    private sealed class SessionTransport(ISecurePeripheral session) : IMcuMgrTransport
    {
        public int MaxFrameLength => SecurePeripheral.MaxMcuMgrFrame;

        public IObservable<bool> Connected => session.Peripheral.Select(state => state.ConnectionState == ConnectionState.Connected).DistinctUntilChanged();

        public Task<byte[]> Exchange(ReadOnlyMemory<byte> frame, CancellationToken cancellationToken = default)
            => session.McuMgr(frame, cancellationToken);
    }

    private void RecordConnectTime(TimeSpan connectTime)
    {
        _totalConnectTicks += connectTime.Ticks;
        _connectSamples++;
        var average = TimeSpan.FromTicks(_totalConnectTicks / _connectSamples);

        Mutate(s => s with
        {
            MinConnectTime = _connectSamples == 1 ? connectTime : TimeSpan.FromTicks(Math.Min(s.MinConnectTime.Ticks, connectTime.Ticks)),
            MaxConnectTime = TimeSpan.FromTicks(Math.Max(s.MaxConnectTime.Ticks, connectTime.Ticks)),
            AverageConnectTime = average,
        });
    }

    private TimeSpan NextCycleDelay()
        => TimeSpan.FromSeconds(Random.Shared.Next(_options.MinCycleDelaySeconds, _options.MaxCycleDelaySeconds + 1));

    private void Mutate(Func<ConnectionTestState, ConnectionTestState> update)
    {
        lock (_mutateLock)
        {
            Publish(update(State));
        }
    }
}
