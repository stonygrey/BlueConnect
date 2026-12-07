// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Linq;
using System.Reactive.Threading.Tasks;

using Google.Protobuf;

using Microsoft.Extensions.Logging;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;
using StonyGrey.BlueConnect.Link.Protocol;

namespace StonyGrey.BlueConnect.Link;

/// <summary>
/// Sends requests as protobuf messages over a Noise-encrypted <see
/// cref="ILink"/> (the link owns the wire framing) and reads the responses
/// from it. It encodes the link commands of link.proto itself, and <see
/// cref="Send"/> carries a request that the application has encoded.
/// Requests are serialized through a gate (GATT is serial) and correlated by
/// id.
/// </summary>
public class SecurePeripheral : ISecurePeripheral
{
    /// <summary>
    /// Cap on a reassembled message. It is not negotiated, so it must equal the
    /// firmware's <c>SEG_MAX_MESSAGE</c>. An encoded protobuf must leave room
    /// for the type byte and the AEAD tag.
    /// </summary>
    public const int MaxFrame = 2304;

    /// <summary>Largest encoded request that still fits under <see cref="MaxFrame"/> once typed and sealed.</summary>
    public static int MaxEncodedRequest => MaxFrame - 1 - LinkProtocol.TagLength;

    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly SecureLink _link;
    private readonly TimeSpan _commandTimeout;
    private int _nextId;
    private int _closeRequested;
    private bool _disposed;

    internal SecurePeripheral(IPeripheral peripheral, BlueConnectOptions options, ILogger logger, LinkSecurity security)
    {
        ArgumentNullException.ThrowIfNull(peripheral);
        ArgumentNullException.ThrowIfNull(options);
        ArgumentNullException.ThrowIfNull(logger);
        ArgumentNullException.ThrowIfNull(security);

        Peripheral = peripheral;
        Logger = logger;
        _commandTimeout = TimeSpan.FromSeconds(options.CommandTimeoutSeconds);
        _link = new SecureLink(peripheral, MaxFrame, security, initiator: true, logger, options.LogPlaintext);
    }

    /// <summary>The device's proven static key, once a secure session is established.</summary>
    public byte[]? RemoteStaticKey => _link.RemoteStaticKey;

    public IPeripheral Peripheral { get; }

    protected ILogger Logger { get; }

    public async Task Establish(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);

        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeout.CancelAfter(_commandTimeout);
            try
            {
                await _link.Establish(timeout.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                throw new TimeoutException($"The Noise handshake timed out after {_commandTimeout.TotalSeconds:F0}s.");
            }
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task<byte[]> Send(ReadOnlyMemory<byte> request, CancellationToken cancellationToken = default)
    {
        var (_, raw) = await Exchange(request, cancellationToken, timeoutOverride: null).ConfigureAwait(false);
        return raw;
    }

    /// <summary>
    /// Longer than the firmware's 30 s registration window
    /// (<c>REGISTRATION_WINDOW_SECONDS</c> in link.c), so that the host is still
    /// waiting when the device answers at the end of the window.
    /// </summary>
    private static readonly TimeSpan RegisterTimeout = TimeSpan.FromSeconds(40);

    public async Task<byte[]> Register(Privilege privilege, CancellationToken cancellationToken = default)
    {
        var request = new Request { RegisterClient = new RegisterRequest { Privilege = privilege } };
        await Invoke(request, Response.ResultOneofCase.Ack, cancellationToken, RegisterTimeout).ConfigureAwait(false);
        return RemoteStaticKey!;
    }

    public async Task Unregister(CancellationToken cancellationToken = default)
    {
        var request = new Request { UnregisterClient = new UnregisterRequest() };
        await Invoke(request, Response.ResultOneofCase.Ack, cancellationToken).ConfigureAwait(false);
    }

    public async Task Enroll(ReadOnlyMemory<byte> clientPublicKey, CancellationToken cancellationToken = default)
    {
        var request = new Request { Enroll = new EnrollRequest { ClientPublicKey = ByteString.CopyFrom(clientPublicKey.Span) } };
        await Invoke(request, Response.ResultOneofCase.Ack, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>The longest MCUmgr frame the device accepts or returns (<c>DFU_FRAME_MAX</c> in dfu.h).</summary>
    public const int MaxMcuMgrFrame = 2048;

    /// <summary>
    /// Longer than the 30 s the firmware waits for MCUmgr's reply
    /// (<c>DFU_REPLY_SECONDS</c> in dfu.c), so that the host is still waiting
    /// when the device reports that MCUmgr did not reply.
    /// </summary>
    private static readonly TimeSpan McuMgrTimeout = TimeSpan.FromSeconds(40);

    public async Task<byte[]> McuMgr(ReadOnlyMemory<byte> frame, CancellationToken cancellationToken = default)
    {
        ArgumentOutOfRangeException.ThrowIfGreaterThan(frame.Length, MaxMcuMgrFrame);

        var request = new Request { Mcumgr = new McuMgrRequest { Frame = ByteString.CopyFrom(frame.Span) } };
        var response = await Invoke(request, Response.ResultOneofCase.Mcumgr, cancellationToken, McuMgrTimeout).ConfigureAwait(false);
        return response.Mcumgr.Frame.ToByteArray();
    }

    /// <summary>
    /// How long <see cref="DisposeAsync"/> waits, from the moment it sends
    /// <c>Close</c>, for the device to disconnect. The firmware disconnects
    /// <c>CLOSE_DELAY_MS</c> (gatt_service.c) after its response.
    /// </summary>
    public static readonly TimeSpan CloseTimeout = TimeSpan.FromSeconds(1);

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
    /// Ends the session and releases the peripheral. When the peripheral is
    /// connected and the handshake has run, <c>Close</c> is the last request
    /// of the session, and the device disconnects after it has answered. The
    /// platform reports that disconnection at once. After its own disconnect
    /// call, Android keeps the radio link up for some seconds, and the device
    /// does not advertise in that time.
    ///
    /// Disposing the peripheral then disconnects from this side if the device
    /// has not done so within <see cref="CloseTimeout"/> or has refused the
    /// request. No <c>Close</c> is sent while a command is in flight.
    /// </summary>
    protected virtual async ValueTask DisposeAsyncCore()
    {
        if (_disposed)
        {
            return;
        }

        if (Interlocked.Exchange(ref _closeRequested, 1) == 0 && Peripheral.IsConnected && _link.IsEstablished && _gate.Wait(0))
        {
            try
            {
                await RequestClose().ConfigureAwait(false);
            }
            finally
            {
                _gate.Release();
            }
        }

        await _link.DisposeAsync().ConfigureAwait(false);
        await Peripheral.DisposeAsync().ConfigureAwait(false);
        ReleaseResources();
    }

    protected virtual void Dispose(bool disposing)
    {
        if (!disposing || _disposed)
        {
            return;
        }

        _link.Dispose();
        Peripheral.Dispose();
        ReleaseResources();
    }

    private void ReleaseResources()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        _gate.Dispose();
    }

    private async Task<Response> Invoke(Request request, Response.ResultOneofCase expected, CancellationToken cancellationToken, TimeSpan? timeoutOverride = null)
    {
        var (response, _) = await Exchange(request.ToByteArray(), cancellationToken, timeoutOverride).ConfigureAwait(false);
        if (response.ResultCase != expected)
        {
            throw new BleTransportException($"The response carried {response.ResultCase} where {expected} was expected.");
        }

        return response;
    }

    /// <summary>
    /// Sends <paramref name="request"/> with a new request id in front of it,
    /// and returns the response with that id, decoded with link.proto and as
    /// the bytes received. A protobuf message is a sequence of fields, so the
    /// encoded id followed by an encoded request is one message. The decoder
    /// skips the fields of a response that link.proto does not declare, which
    /// are the result of an application command.
    /// </summary>
    private async Task<(Response Response, byte[] Raw)> Exchange(ReadOnlyMemory<byte> request, CancellationToken cancellationToken, TimeSpan? timeoutOverride)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);

        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            return await ExchangeCore(request, cancellationToken, timeoutOverride ?? _commandTimeout).ConfigureAwait(false);
        }
        finally
        {
            _gate.Release();
        }
    }

    /// <summary>The exchange itself. The caller holds the gate.</summary>
    private async Task<(Response Response, byte[] Raw)> ExchangeCore(ReadOnlyMemory<byte> request, CancellationToken cancellationToken, TimeSpan commandTimeout)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(commandTimeout);

        var id = (uint)Interlocked.Increment(ref _nextId);
        var header = new Request { Id = id }.ToByteArray();
        var body = new byte[header.Length + request.Length];
        header.CopyTo(body, 0);
        request.Span.CopyTo(body.AsSpan(header.Length));
        if (body.Length > MaxEncodedRequest)
        {
            // The caller's request is what is wrong, so this is an
            // ArgumentException. Nothing has been sent, and the session
            // stays open.
            throw new ArgumentException(
                $"Encoded request is {body.Length} bytes; the maximum is {MaxEncodedRequest} (type + AEAD tag must fit under {MaxFrame}).");
        }

        try
        {
            await _link.Send(body, timeout.Token).ConfigureAwait(false);

            while (true)
            {
                var raw = await _link.Receive(timeout.Token).ConfigureAwait(false);

                Response response;
                try
                {
                    response = Response.Parser.ParseFrom(raw);
                }
                catch (InvalidProtocolBufferException ex)
                {
                    throw new BleTransportException("Undecodable frame; the stream is desynchronized.", ex);
                }

                if (response.Id != id)
                {
                    Logger.Here().LogDebug("Dropping stale response {StaleId} while awaiting {ExpectedId}.", response.Id, id);
                    continue;
                }

                if (response.Status != Status.Ok)
                {
                    throw new CommandException(response.Status, response.Detail);
                }

                return (response, raw);
            }
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            throw new TimeoutException($"The command timed out after {commandTimeout.TotalSeconds:F0}s.");
        }
    }

    /// <summary>
    /// Sends <c>Close</c> and waits for the device to disconnect. The wait
    /// ends early when the device refuses the request or the request fails.
    /// The device can disconnect before its response has been read, and the
    /// request then fails or stays unanswered, so the response and the
    /// disconnection are awaited together.
    /// </summary>
    private async Task RequestClose()
    {
        using var timeout = new CancellationTokenSource(CloseTimeout);

        // The subscription is made before the request is written, so the
        // disconnection is not missed.
        var disconnection = Peripheral
            .FirstAsync(state => state.ConnectionState == ConnectionState.Disconnected)
            .ToTask(timeout.Token);
        var response = ExchangeCore(new Request { Close = new CloseRequest() }.ToByteArray(), timeout.Token, CloseTimeout);

        var disconnected = false;
        try
        {
            if (await Task.WhenAny(disconnection, response).ConfigureAwait(false) == response)
            {
                await response.ConfigureAwait(false);
            }

            await disconnection.ConfigureAwait(false);
            disconnected = true;
        }
        catch (Exception ex) when (ex is not OperationCanceledException && Peripheral.IsConnected)
        {
            Logger.Here().LogDebug("Close failed ({Reason}).", ex.Message);
        }
        catch (Exception)
        {
            // The wait ran out, or the request failed because the device
            // had disconnected.
            disconnected = !Peripheral.IsConnected;
        }

        // The request still reads from the link when the disconnection came
        // first, and the link is disposed next.
        await timeout.CancelAsync().ConfigureAwait(false);
        await Task.WhenAll(disconnection, response).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);

        if (!disconnected)
        {
            Logger.Here().LogDebug("The device did not disconnect after Close. Disconnecting from this side.");
        }
    }
}
