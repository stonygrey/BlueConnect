// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Linq;
using System.Reactive.Subjects;

using Microsoft.Extensions.Logging;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Verdigris;
using StonyGrey.McuMgr;

using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

/// <summary>
/// The transport the MCUmgr client sends its frames through. Each frame goes
/// to the device in a <c>McuMgr</c> command on a high privilege Noise session,
/// and the command's reply is the frame MCUmgr answered with.
///
/// The session is opened when a frame is first sent, and again after the
/// device has reset into new firmware. The device is looked up in the scan
/// list by its id, so a device that has changed its address is still reached.
/// </summary>
internal sealed class NoiseMcuMgrTransport : IMcuMgrTransport, IAsyncDisposable
{
    /// <summary>
    /// After a reset the device takes time to exchange its image slots and
    /// start advertising. A device that is not found is looked for again until
    /// this time has passed.
    /// </summary>
    private static readonly TimeSpan Reappear = TimeSpan.FromSeconds(90);

    private readonly string _deviceId;
    private readonly IScanner _scanner;
    private readonly INoiseCredentialService _noiseCredentialService;
    private readonly BlueConnectOptions _options;
    private readonly ILogger _logger;
    private readonly BehaviorSubject<bool> _connected = new(false);
    private readonly SemaphoreSlim _gate = new(1, 1);
    private IVerdigrisPeripheral? _session;
    private IDisposable? _watch;

    public NoiseMcuMgrTransport(string deviceId, IScanner scanner, INoiseCredentialService noiseCredentialService, BlueConnectOptions options, ILogger logger)
    {
        _deviceId = deviceId;
        _scanner = scanner;
        _noiseCredentialService = noiseCredentialService;
        _options = options;
        _logger = logger;
    }

    public int MaxFrameLength => VerdigrisPeripheral.MaxMcuMgrFrame;

    public IObservable<bool> Connected => _connected.DistinctUntilChanged();

    public async Task<byte[]> Exchange(ReadOnlyMemory<byte> frame, CancellationToken cancellationToken = default)
    {
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            // A session whose connection has closed, as it does when the
            // device resets, is replaced by a new one.
            if (_session is { Peripheral.IsConnected: false })
            {
                await Close().ConfigureAwait(false);
            }

            var session = _session ??= await Open(cancellationToken).ConfigureAwait(false);
            try
            {
                return await session.McuMgr(frame, cancellationToken).ConfigureAwait(false);
            }
            catch (Exception ex) when (ex is not VerdigrisException and not OperationCanceledException)
            {
                // The link failed. The next frame opens a new session.
                await Close().ConfigureAwait(false);
                throw;
            }
        }
        finally
        {
            _gate.Release();
        }
    }

    public async ValueTask DisposeAsync()
    {
        await _gate.WaitAsync().ConfigureAwait(false);
        try
        {
            await Close().ConfigureAwait(false);
        }
        finally
        {
            _gate.Release();
        }

        _connected.Dispose();
        _gate.Dispose();
    }

    private async Task<IVerdigrisPeripheral> Open(CancellationToken cancellationToken)
    {
        var security = await _noiseCredentialService.GetLinkSecurity(_deviceId, PairingRole.High, cancellationToken).ConfigureAwait(false);
        var deadline = DateTimeOffset.UtcNow + Reappear;
        while (true)
        {
            IVerdigrisPeripheral? session = null;
            try
            {
                var advertisement = await _noiseCredentialService.FindDevice(_deviceId, cancellationToken).ConfigureAwait(false);
                session = _scanner.CreateVerdigrisPeripheral(advertisement, _options, _logger, security);
                await session.Peripheral.Connect(cancellationToken).ConfigureAwait(false);
                if (session.Peripheral is IThroughputControl control)
                {
                    await control.RequestHighThroughput(cancellationToken).ConfigureAwait(false);
                }

                var opened = session;
                _watch = opened.Peripheral
                    .Where(state => state.ConnectionState == ConnectionState.Disconnected)
                    .Take(1)
                    .Subscribe(_ => _connected.OnNext(false));
                _connected.OnNext(true);
                return opened;
            }
            catch (BlueConnectException ex) when (ex is not VerdigrisException && DateTimeOffset.UtcNow < deadline)
            {
                if (session is not null)
                {
                    await session.DisposeAsync().ConfigureAwait(false);
                }

                await Task.Delay(TimeSpan.FromSeconds(1), cancellationToken).ConfigureAwait(false);
            }
        }
    }

    private async Task Close()
    {
        _watch?.Dispose();
        _watch = null;
        if (_session is { } session)
        {
            _session = null;
            await session.DisposeAsync().ConfigureAwait(false);
        }

        _connected.OnNext(false);
    }
}
