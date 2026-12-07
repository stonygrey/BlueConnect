// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Diagnostics;
using System.Reactive.Linq;
using System.Reactive.Subjects;

using Microsoft.Extensions.Logging;

using StonyGrey.BlueConnect.Abstractions;

namespace StonyGrey.BlueConnect.Core;

/// <summary>
/// Platform-agnostic peripheral machinery: connect/disconnect orchestration
/// with timeout handling, the received-payload queue behind <see cref="Read"/>,
/// MTU-chunked writes, state publication, and canonical disposal. Platform
/// backends implement the *Core methods against their native GATT stack and
/// feed inbound notifications through <see cref="EnqueueReceived"/>.
/// </summary>
public abstract class PeripheralBase : IPeripheral
{
    private readonly ScannerBase _scanner;
    private readonly IAdvertisement _initial;
    private readonly PeripheralState _state = new();
    private readonly Subject<PeripheralState> _stateChanges = new();
    private readonly SemaphoreSlim _packetSignal = new(0);
    private DateTimeOffset _lastActivity = DateTimeOffset.Now;
    private volatile bool _isConnected;
    private int _disposed;

    protected PeripheralBase(ScannerBase scanner, IAdvertisement advertisement, BlueConnectOptions options)
    {
        _scanner = scanner;
        _initial = advertisement;
        Options = options;
        Logger = scanner.Logger;
    }

    protected BlueConnectOptions Options { get; }

    /// <summary>Inherited from the scanner that created this peripheral.</summary>
    protected ILogger Logger { get; }

    protected bool IsDisposed => Volatile.Read(ref _disposed) != 0;

    /// <summary>
    /// The device's latest advertisement, which holds the address to connect
    /// to. Falls back to the advertisement this peripheral was created from
    /// once the scanner has dropped the device.
    /// </summary>
    public IAdvertisement Advertisement => _scanner.Current(_initial.Id) ?? _initial;

    public TimeSpan IdleTime => DateTimeOffset.Now - _lastActivity;

    public bool IsConnected => _isConnected;

    public abstract int MTU { get; }

    public IDisposable Subscribe(IObserver<PeripheralState> observer) => _stateChanges.Subscribe(observer);

    /// <summary>Pause between connect attempts.</summary>
    public static readonly TimeSpan ConnectRetryDelay = TimeSpan.FromSeconds(1);

    /// <summary>How recent the device's last advertisement must be for a connect to start at once.</summary>
    private static readonly TimeSpan HeardWithin = TimeSpan.FromSeconds(2);

    /// <summary>How long a connect waits for the device to advertise when its last advertisement is older.</summary>
    private static readonly TimeSpan WaitToBeHeard = TimeSpan.FromSeconds(3);

    /// <summary>
    /// Connects, retrying failed attempts for <see
    /// cref="BlueConnectOptions.ConnectRetryTimeoutSeconds"/>. Each attempt is
    /// bounded by <see cref="BlueConnectOptions.ConnectTimeoutSeconds"/>.
    /// Cancellation and disposal end the retries at once. When the window is
    /// spent, the last failure is reported inside a <see
    /// cref="TimeoutException"/>.
    /// </summary>
    public async Task Connect(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(IsDisposed, this);

        var unbounded = Options.ConnectRetryTimeoutSeconds <= 0;
        var window = TimeSpan.FromSeconds(Options.ConnectRetryTimeoutSeconds);
        var attemptTimeout = TimeSpan.FromSeconds(Options.ConnectTimeoutSeconds);
        var started = Stopwatch.GetTimestamp();

        for (var attempt = 1; ; attempt++)
        {
            var remaining = unbounded ? attemptTimeout : window - Stopwatch.GetElapsedTime(started);

            try
            {
                await ConnectOnce(Min(attemptTimeout, remaining), cancellationToken).ConfigureAwait(false);
                return;
            }
            catch (Exception ex) when (ex is not OperationCanceledException && !IsDisposed)
            {
                var elapsed = Stopwatch.GetElapsedTime(started);
                if (!unbounded && elapsed + ConnectRetryDelay >= window)
                {
                    throw new TimeoutException(
                        $"Connecting to '{Advertisement.LocalName}' did not succeed within {Options.ConnectRetryTimeoutSeconds}s " +
                        $"({attempt} attempt(s); last failure: {ex.Message})", ex);
                }

                Logger.Here().LogWarning(
                    "Connect attempt {Attempt} to '{Device}' failed after {Elapsed:F1}s ({Reason}); retrying.",
                    attempt, Advertisement.LocalName, elapsed.TotalSeconds, ex.Message);
                await Task.Delay(ConnectRetryDelay, cancellationToken).ConfigureAwait(false);

                if (Options.RetryOnlyWhileAdvertising && !IsPresent)
                {
                    throw new BleTransportException(
                        $"'{Advertisement.LocalName}' is no longer advertising; giving up after {attempt} attempt(s) " +
                        $"(last failure: {ex.Message})", ex);
                }
            }
        }
    }

    /// <summary>
    /// True while the scanner has seen an advertisement from this device
    /// within its expiry window. Judged by timestamp, not by cache presence:
    /// a connecting peripheral is registered with the scanner and its entry
    /// is never expired.
    /// </summary>
    private bool IsPresent
        => _scanner.LastSeen(_initial.Id) is { } seen
            && DateTimeOffset.Now - seen <= TimeSpan.FromSeconds(BlueConnectConstants.ScannerExpirationSeconds);

    /// <summary>One bounded attempt: platform connect, then the connected state.</summary>
    private async Task ConnectOnce(TimeSpan attemptTimeout, CancellationToken cancellationToken)
    {
        // The device changes address from time to time and does not advertise
        // while connected, so an old advertisement may hold an address it has
        // left. The attempt waits a moment to hear the device again, then goes
        // ahead with the address it has.
        if (_scanner.IsScanning)
        {
            await _scanner
                .SeenSince(_initial.Id, DateTimeOffset.Now - HeardWithin, WaitToBeHeard, cancellationToken)
                .ConfigureAwait(false);
        }

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(attemptTimeout);

        _scanner.Register(this);

        try
        {
            await ConnectWhereHeard(timeout.Token).ConfigureAwait(false);

            _isConnected = true;
            Touch();
            Publish(ConnectionState.Connected);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            AbortConnect();
            throw new TimeoutException($"Connecting to '{Advertisement.LocalName}' timed out after {attemptTimeout.TotalSeconds:F0}s.");
        }
        catch
        {
            AbortConnect();
            throw;
        }
    }

    /// <summary>
    /// Runs <see cref="ConnectCore"/>, which connects to the address in the
    /// device's latest advertisement.
    ///
    /// A connection to an address the device has left is never made, and the
    /// attempt would run until its timeout. When the scanner hears the device
    /// at another address while <see cref="ConnectCore"/> runs, that call is
    /// cancelled and aborted, and a new one connects to the new address.
    /// </summary>
    private async Task ConnectWhereHeard(CancellationToken cancellationToken)
    {
        while (true)
        {
            var platformId = Advertisement.PlatformId;
            var moved = new TaskCompletionSource<IAdvertisement>(TaskCreationOptions.RunContinuationsAsynchronously);
            using var attempt = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);

            // The stream fails when the scanner has been disposed. The
            // connect then runs without it.
            using var heard = _scanner
                .HeardAtAnotherAddress(_initial.Id, platformId)
                .Subscribe(advertisement => moved.TrySetResult(advertisement), _ => { });

            var connect = ConnectCore(attempt.Token);
            await Task.WhenAny(connect, moved.Task).ConfigureAwait(false);
            if (connect.IsCompleted)
            {
                await connect.ConfigureAwait(false);
                return;
            }

            var advertisement = await moved.Task.ConfigureAwait(false);
            Logger.Here().LogInformation(
                "'{Device}' changed address from {Old} to {New} during the connect. Connecting to the new address.",
                advertisement.LocalName, platformId, advertisement.PlatformId);
            await attempt.CancelAsync().ConfigureAwait(false);
            await connect.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            await AbortConnectAsync(cancellationToken).ConfigureAwait(false);
        }
    }

    private static TimeSpan Min(TimeSpan a, TimeSpan b) => a < b ? a : b;

    public async Task Disconnect(CancellationToken cancellationToken = default)
    {
        if (!_isConnected)
        {
            return;
        }

        await DisconnectCore(cancellationToken).ConfigureAwait(false);
        _isConnected = false;
        Publish(ConnectionState.Disconnected);
    }

    public async Task<byte[]> Read(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(IsDisposed, this);

        while (true)
        {
            if (_state.Received.TryDequeue(out var payload))
            {
                return payload;
            }

            await _packetSignal.WaitAsync(cancellationToken).ConfigureAwait(false);
        }
    }

    public async Task Write(IEnumerable<byte> bytes, CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(IsDisposed, this);

        if (!_isConnected)
        {
            throw new InvalidOperationException("Peripheral is not connected.");
        }

        var payload = bytes as byte[] ?? bytes.ToArray();
        var sent = 0;
        foreach (var chunk in AttValues.Split(payload, MTU))
        {
            // Only the last value of a call is acknowledged. The device
            // confirms it after it has taken the values before it, so the
            // call is paced as a whole and not one value at a time.
            sent += chunk.Length;
            await WriteChunk(chunk, acknowledged: sent == payload.Length, cancellationToken).ConfigureAwait(false);
        }

        Touch();
    }

    public void Dispose()
    {
        Dispose(disposing: true);
        GC.SuppressFinalize(this);
    }

    public async ValueTask DisposeAsync()
    {
        await DisposeAsyncCore().ConfigureAwait(false);
        Dispose(disposing: false);
        GC.SuppressFinalize(this);
    }

    /// <summary>
    /// Disconnects (bounded) before releasing, so a subsequent connect attempt
    /// to the same peripheral never overlaps teardown still in flight.
    /// </summary>
    protected virtual async ValueTask DisposeAsyncCore()
    {
        if (IsDisposed)
        {
            return;
        }

        try
        {
            if (_isConnected)
            {
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                await Disconnect(timeout.Token).ConfigureAwait(false);
            }
            else
            {
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                await AbortConnectAsync(timeout.Token).ConfigureAwait(false);
            }
        }
        catch (Exception ex)
        {
            // Disposal must not throw; the cleanup below still runs.
            Logger.Here().LogWarning(ex, "Teardown of '{Device}' failed during async disposal; releasing resources anyway.", Advertisement.LocalName);
        }

        ReleaseResources();
    }

    /// <summary>
    /// The sync path cannot wait for teardown confirmation; it requests
    /// cancellation and releases immediately. Prefer <see cref="DisposeAsync"/>.
    /// </summary>
    protected virtual void Dispose(bool disposing)
    {
        if (!disposing || IsDisposed)
        {
            return;
        }

        AbortConnect();
        ReleaseResources();
    }

    /// <summary>Establish the link and prepare NUS (discovery, notification subscription).</summary>
    protected abstract Task ConnectCore(CancellationToken cancellationToken);

    /// <summary>Tear the link down, waiting for platform confirmation where the stack provides it.</summary>
    protected abstract Task DisconnectCore(CancellationToken cancellationToken);

    /// <summary>Write one MTU-sized chunk to the NUS RX characteristic with response.</summary>
    protected abstract Task WriteChunk(byte[] chunk, bool acknowledged, CancellationToken cancellationToken);

    /// <summary>Synchronously cancel any in-flight connect/link without waiting for confirmation.</summary>
    protected abstract void AbortConnect();

    /// <summary>
    /// Asynchronously cancel an in-flight connect, waiting for platform
    /// confirmation where possible. Defaults to the sync abort.
    /// </summary>
    protected virtual Task AbortConnectAsync(CancellationToken cancellationToken)
    {
        AbortConnect();
        return Task.CompletedTask;
    }

    /// <summary>
    /// Runs the teardown exactly once, no matter how many threads race into
    /// it: platform cleanup first (detaching native callbacks), then the
    /// shared resources.
    /// </summary>
    protected void ReleaseResources()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0)
        {
            return;
        }

        ReleaseCore();
        _scanner.Unregister(this);
        _isConnected = false;
        _stateChanges.OnCompleted();
        _stateChanges.Dispose();
        _packetSignal.Dispose();
    }

    /// <summary>
    /// Platform teardown: release native handles and detach callbacks.
    /// Guaranteed to run exactly once, before the shared cleanup.
    /// </summary>
    protected virtual void ReleaseCore()
    {
    }

    /// <summary>Queues an inbound notification payload for <see cref="Read"/>.</summary>
    protected void EnqueueReceived(byte[] payload)
    {
        // A native notification can arrive during disposal. Drop it.
        if (IsDisposed)
        {
            return;
        }

        _state.Received.Enqueue(payload);
        Touch();
        Publish(_state.ConnectionState);
        try
        {
            _packetSignal.Release();
        }
        catch (ObjectDisposedException ex)
        {
            Logger.Here().LogDebug(ex, "Notification from '{Device}' dropped: peripheral was disposed concurrently.", Advertisement.LocalName);
        }
    }

    /// <summary>Marks an unrequested link drop (requested disconnects go through <see cref="Disconnect"/>).</summary>
    protected void OnUnexpectedDisconnect()
    {
        if (!_isConnected)
        {
            return;
        }

        _isConnected = false;
        Publish(ConnectionState.Disconnected);
    }

    protected void Touch() => _lastActivity = DateTimeOffset.Now;

    private void Publish(ConnectionState connectionState)
    {
        _state.ConnectionState = connectionState;
        _state.Rssi = Advertisement.Rssi.ValueDbm;
        try
        {
            _stateChanges.OnNext(_state);
        }
        catch (ObjectDisposedException ex)
        {
            Logger.Here().LogDebug(ex, "State change for '{Device}' dropped: peripheral was disposed concurrently.", Advertisement.LocalName);
        }
    }
}
