// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Linq;
using System.Reactive.Threading.Tasks;

using Google.Protobuf;

using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

using Zaffre.Protocol;
using Zaffre.Services;
using Zaffre.Services.Abstractions;

using LinkRequest = StonyGrey.BlueConnect.Link.Protocol.Request;

namespace Zaffre.Core.Tests;

/// <summary>
/// <see cref="SessionService"/> over a <see cref="FakeScanner"/>: what it
/// publishes when a session opens, when <see cref="SessionService.Close"/>
/// ends it, and when the peripheral reports that the connection closed.
/// </summary>
public class SessionServiceTests
{
    private const string DeviceId = "AEFFF50F7461F6BC";

    private static readonly TimeSpan Wait = TimeSpan.FromSeconds(5);

    private readonly FakeScanner _scanner = new();
    private readonly SessionService _sessions;

    public SessionServiceTests()
    {
        _sessions = new SessionService(_scanner, Options.Create(new BlueConnectOptions()), NullLogger<SessionService>.Instance);
    }

    [Fact]
    public void NoSessionIsOpenAtTheStart()
    {
        Assert.Equal(new SessionState(), _sessions.State);
        Assert.False(_sessions.State.IsOpen);
        Assert.Null(_sessions.With(DeviceId));
    }

    [Fact]
    public async Task OpenPublishesTheDeviceAndTheTier()
    {
        await Open(RegistrationRole.High);

        Assert.Equal(new SessionState(DeviceId, RegistrationRole.High, Lost: false), _sessions.State);
        Assert.True(_sessions.State.IsOpen);
        Assert.True(_scanner.Created.Single().IsConnected);
    }

    [Fact]
    public async Task ADisconnectFromThePeripheralPublishesLost()
    {
        await Open(RegistrationRole.Low);

        _scanner.Created.Single().Drop();
        var state = await _sessions.Where(s => !s.IsOpen).FirstAsync().ToTask().WaitAsync(Wait);

        Assert.Equal(new SessionState(Lost: true), state);
        Assert.Null(_sessions.With(DeviceId));
    }

    [Fact]
    public async Task ClosePublishesNotLostAndSendsClose()
    {
        await Open(RegistrationRole.High);

        await _sessions.Close();

        Assert.Equal(new SessionState(), _sessions.State);
        Assert.Null(_sessions.With(DeviceId));
        var peripheral = _scanner.Created.Single();
        Assert.Equal([LinkRequest.OpOneofCase.Close], peripheral.Requests);
        Assert.False(peripheral.ConnectedAtDispose);
    }

    [Fact]
    public async Task CloseWithNoSessionAfterALossClearsLost()
    {
        await Open(RegistrationRole.High);
        _scanner.Created.Single().Drop();
        await _sessions.Where(s => s.Lost).FirstAsync().ToTask().WaitAsync(Wait);

        await _sessions.Close();

        Assert.Equal(new SessionState(), _sessions.State);
    }

    [Fact]
    public async Task CloseWithNoSessionPublishesNothing()
    {
        var published = new List<SessionState>();
        using var subscription = _sessions.Subscribe(published.Add);

        await _sessions.Close();

        Assert.Equal([new SessionState()], published);
    }

    [Fact]
    public async Task OpenAfterALossPublishesNotLost()
    {
        await Open(RegistrationRole.High);
        _scanner.Created.Single().Drop();
        await _sessions.Where(s => s.Lost).FirstAsync().ToTask().WaitAsync(Wait);

        await Open(RegistrationRole.Low);

        Assert.Equal(new SessionState(DeviceId, RegistrationRole.Low, Lost: false), _sessions.State);
        Assert.Equal(2, _scanner.Created.Count);
    }

    [Fact]
    public async Task ASecondOpenThrowsAndKeepsTheFirstSession()
    {
        await Open(RegistrationRole.High);
        var first = _sessions.With(DeviceId);

        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() => Open(RegistrationRole.Low));

        Assert.Equal("A session is already open. Disconnect first.", ex.Message);
        Assert.Same(first, _sessions.With(DeviceId));
        Assert.Equal(RegistrationRole.High, _sessions.State.Role);
        Assert.Same(first!.Peripheral, _scanner.Created.Single());
    }

    [Fact]
    public async Task ARequestThatIsTooLongIsRefusedAsAnArgumentAndTheSessionStaysOpen()
    {
        await Open(RegistrationRole.Low);

        // No command of application.proto has a field that can be this long,
        // so the request carries 3000 bytes in field 16, which it does not
        // declare and keeps as an unknown field.
        var request = Request.Parser.ParseFrom([0x82, 0x01, 0xB8, 0x17, .. new byte[3000]]);

        var ex = await Assert.ThrowsAsync<ArgumentException>(() => _sessions.With(DeviceId)!.Invoke(request));

        Assert.Equal("Encoded request is 3006 bytes; the maximum is 2287 (type + AEAD tag must fit under 2304).", ex.Message);
        Assert.Equal(new SessionState(DeviceId, RegistrationRole.Low), _sessions.State);
    }

    [Fact]
    public async Task WithReturnsTheSessionOnlyForItsDevice()
    {
        await Open(RegistrationRole.High);

        var session = _sessions.With(DeviceId);

        Assert.NotNull(session);
        Assert.Same(_scanner.Created.Single(), session.Peripheral);
        Assert.Null(_sessions.With("0000000000000000"));
    }

    private Task Open(RegistrationRole role)
        => _sessions
            .Open(new FakeAdvertisement(DeviceId), role, new LinkSecurity(LinkIdentity.Generate(), PinnedPeerKey: null))
            .WaitAsync(Wait);
}
