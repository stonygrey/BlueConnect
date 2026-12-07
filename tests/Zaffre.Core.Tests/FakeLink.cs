// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Disposables;
using System.Reactive.Subjects;
using System.Threading.Channels;

using Microsoft.Extensions.Logging.Abstractions;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;
using StonyGrey.BlueConnect.Secure;

using Google.Protobuf;

using LinkRequest = StonyGrey.BlueConnect.Link.Protocol.Request;
using LinkResponse = StonyGrey.BlueConnect.Link.Protocol.Response;
using LinkStatus = StonyGrey.BlueConnect.Link.Protocol.Status;

namespace Zaffre.Core.Tests;

/// <summary>An advertisement with a fixed id, stamped with the time it was created.</summary>
internal sealed class FakeAdvertisement(string id) : IAdvertisement
{
    public string Id => id;
    public string PlatformId => id;
    public string LocalName => "fake";
    public bool IsConnectable => true;
    public bool IsSecured => true;
    public int Model => 0;
    public ReadOnlyMemory<byte> IdentityTokens => default;
    public Rssi Rssi => new(-50, -50, -50);
    public DateTimeOffset Timestamp { get; } = DateTimeOffset.Now;
    public bool Equals(IAdvertisement? other) => other?.Id == Id;
}

/// <summary>
/// A scanner with no radio. <see cref="CreatePeripheral"/> returns a <see
/// cref="FakePeripheral"/> and keeps it in <see cref="Created"/>, so that a
/// test can close its connection. A peripheral answers commands with <see
/// cref="Answer"/> when a test sets it. <see cref="ScanForDevice"/> throws <see
/// cref="TimeoutException"/>, as a scanner does for a device that does not
/// advertise.
/// </summary>
internal sealed class FakeScanner : IScanner
{
    public List<FakePeripheral> Created { get; } = [];

    /// <summary>The device's answer to a request: an encoded <c>Response</c> for an encoded <c>Request</c>.</summary>
    public Func<byte[], byte[]>? Answer { get; set; }

    public IReadOnlyList<IAdvertisement> Peripherals => [];
    public IReadOnlyList<IdentityKey> IdentityKeys { get; set; } = [];
    public (int MinDbm, int MaxDbm) RssiLimits => (-127, 20);
    public bool IsScanning => true;

    public Task Start(CancellationToken cancellationToken = default) => Task.CompletedTask;

    public IPeripheral CreatePeripheral(IAdvertisement advertisement)
    {
        var peripheral = new FakePeripheral(advertisement, Answer);
        Created.Add(peripheral);
        return peripheral;
    }

    public Task<IAdvertisement> ScanForDevice(Predicate<IAdvertisement> predicate, int timeoutSeconds = BlueConnectConstants.ScannerExpirationSeconds, bool skipCache = false, CancellationToken cancellationToken = default)
        => Task.FromException<IAdvertisement>(new TimeoutException("No advertisement matched."));

    public IDisposable Subscribe(IObserver<ScanState> observer) => Disposable.Empty;

    public void Dispose()
    {
    }

    public ValueTask DisposeAsync() => ValueTask.CompletedTask;
}

/// <summary>What the device's end of a <see cref="FakePeripheral"/> does with a <c>Close</c> request.</summary>
internal enum OnClose
{
    /// <summary>It answers and closes the connection, as the firmware does.</summary>
    Disconnect,

    /// <summary>It closes the connection without an answer. The host's read fails, and no state is published.</summary>
    FailTheRead,

    /// <summary>It answers <c>STATUS_UNKNOWN_OP</c> and stays connected.</summary>
    Refuse,

    /// <summary>It answers and stays connected.</summary>
    StayConnected,
}

/// <summary>
/// The host's end of an in-memory connection. <see cref="Connect"/> starts
/// the device's end, which answers the Noise handshake with a <see
/// cref="SecureLink"/> as the responder and a key of its own. The device's end
/// serves <c>Close</c> itself, as <see cref="OnClose"/> says. It answers any
/// other command with <c>answer</c>, and answers none when that is null.
/// <see cref="Drop"/> closes the connection from the
/// device's end, as a device does when it resets.
/// </summary>
internal sealed class FakePeripheral(IAdvertisement advertisement, Func<byte[], byte[]>? answer = null) : IPeripheral
{
    private readonly BehaviorSubject<PeripheralState> _state = new(new PeripheralState());
    private readonly Channel<byte[]> _toHost = Channel.CreateUnbounded<byte[]>();
    private readonly Channel<byte[]> _toDevice = Channel.CreateUnbounded<byte[]>();
    private readonly CancellationTokenSource _device = new();
    private readonly List<LinkRequest.OpOneofCase> _requests = [];

    public IAdvertisement Advertisement => advertisement;
    public TimeSpan IdleTime => TimeSpan.Zero;
    public bool IsConnected { get; private set; }
    public int MTU => 244;

    public OnClose OnClose { get; set; } = OnClose.Disconnect;

    /// <summary>The link command of each request the device received, in order. An application request is <c>None</c>.</summary>
    public IReadOnlyList<LinkRequest.OpOneofCase> Requests
    {
        get
        {
            lock (_requests)
            {
                return [.. _requests];
            }
        }
    }

    /// <summary>Whether the connection was open when the peripheral was disposed; null before that.</summary>
    public bool? ConnectedAtDispose { get; private set; }

    public Task Connect(CancellationToken cancellationToken = default)
    {
        IsConnected = true;
        _state.OnNext(new PeripheralState { ConnectionState = ConnectionState.Connected });
        _ = Task.Run(Respond);
        return Task.CompletedTask;
    }

    public Task Disconnect(CancellationToken cancellationToken = default)
    {
        Close();
        return Task.CompletedTask;
    }

    /// <summary>Closes the connection with no call to <see cref="Disconnect"/>.</summary>
    public void Drop() => Close();

    public Task<byte[]> Read(CancellationToken cancellationToken = default)
        => _toHost.Reader.ReadAsync(cancellationToken).AsTask();

    public Task Write(IEnumerable<byte> bytes, CancellationToken cancellationToken = default)
    {
        foreach (var value in AttValues.Split(bytes as byte[] ?? bytes.ToArray(), MTU))
        {
            _toDevice.Writer.TryWrite(value);
        }

        return Task.CompletedTask;
    }

    public IDisposable Subscribe(IObserver<PeripheralState> observer) => _state.Subscribe(observer);

    public void Dispose()
    {
        ConnectedAtDispose ??= IsConnected;
        IsConnected = false;
        _device.Cancel();
    }

    public ValueTask DisposeAsync()
    {
        Dispose();
        return ValueTask.CompletedTask;
    }

    private void Close()
    {
        if (!IsConnected)
        {
            return;
        }

        IsConnected = false;
        _device.Cancel();
        _state.OnNext(new PeripheralState { ConnectionState = ConnectionState.Disconnected });
    }

    private async Task Respond()
    {
        var security = new LinkSecurity(LinkIdentity.Generate(), PinnedPeerKey: null);
        using var link = new SecureLink(new DeviceEnd(this), SecurePeripheral.MaxFrame, security, initiator: false, NullLogger.Instance);
        try
        {
            await link.Establish(_device.Token);
            while (true)
            {
                var body = await link.Receive(_device.Token);
                var request = LinkRequest.Parser.ParseFrom(body);
                lock (_requests)
                {
                    _requests.Add(request.OpCase);
                }

                if (request.OpCase != LinkRequest.OpOneofCase.Close)
                {
                    if (answer is not null)
                    {
                        await link.Send(answer(body), _device.Token);
                    }

                    continue;
                }

                if (OnClose == OnClose.FailTheRead)
                {
                    IsConnected = false;
                    _toHost.Writer.TryComplete(new BleTransportException("disconnected"));
                    return;
                }

                var response = OnClose == OnClose.Refuse
                    ? new LinkResponse { Id = request.Id, Status = LinkStatus.UnknownOp }
                    : new LinkResponse { Id = request.Id, Ack = new StonyGrey.BlueConnect.Link.Protocol.AckResponse() };
                await link.Send(response.ToByteArray(), _device.Token);
                if (OnClose == OnClose.Disconnect)
                {
                    Close();
                    return;
                }
            }
        }
        catch (OperationCanceledException)
        {
        }
    }

    /// <summary>The device's end: it reads what the host wrote and writes what the host reads.</summary>
    private sealed class DeviceEnd(FakePeripheral host) : IPeripheral
    {
        public IAdvertisement Advertisement => host.Advertisement;
        public TimeSpan IdleTime => TimeSpan.Zero;
        public bool IsConnected => host.IsConnected;
        public int MTU => host.MTU;

        public Task Connect(CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task Disconnect(CancellationToken cancellationToken = default) => Task.CompletedTask;

        public Task<byte[]> Read(CancellationToken cancellationToken = default)
            => host._toDevice.Reader.ReadAsync(cancellationToken).AsTask();

        public Task Write(IEnumerable<byte> bytes, CancellationToken cancellationToken = default)
        {
            foreach (var value in AttValues.Split(bytes as byte[] ?? bytes.ToArray(), MTU))
            {
                host._toHost.Writer.TryWrite(value);
            }

            return Task.CompletedTask;
        }

        public IDisposable Subscribe(IObserver<PeripheralState> observer) => host.Subscribe(observer);

        public void Dispose()
        {
        }

        public ValueTask DisposeAsync() => ValueTask.CompletedTask;
    }
}
