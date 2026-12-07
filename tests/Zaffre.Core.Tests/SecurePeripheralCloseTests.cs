// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Diagnostics;

using Google.Protobuf;

using Microsoft.Extensions.Logging.Abstractions;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;
using StonyGrey.BlueConnect.Link.Protocol;
using StonyGrey.BlueConnect.Secure;

namespace Zaffre.Core.Tests;

/// <summary>
/// How a <see cref="SecurePeripheral"/> ends its session when it is disposed:
/// when it sends <c>Close</c>, and how long it waits for the device to
/// disconnect.
/// </summary>
public class SecurePeripheralCloseTests
{
    /// <summary>The timers behind the waits may run this much short of <see cref="SecurePeripheral.CloseTimeout"/>.</summary>
    private static readonly TimeSpan TimerTolerance = TimeSpan.FromMilliseconds(50);

    private readonly FakeScanner _scanner = new() { Answer = Acknowledge };

    [Fact]
    public async Task DisposeAsyncSendsCloseLastAndReturnsWhenTheDeviceDisconnects()
    {
        var (session, peripheral) = await Connect(OnClose.Disconnect);
        await session.Unregister();

        var elapsed = await TimeDisposal(session);

        Assert.Equal([Request.OpOneofCase.UnregisterClient, Request.OpOneofCase.Close], peripheral.Requests);
        // The device had disconnected, so the peripheral was not connected when it was disposed.
        Assert.False(peripheral.ConnectedAtDispose);
        Assert.True(elapsed < SecurePeripheral.CloseTimeout, $"Disposal took {elapsed}.");
    }

    [Fact]
    public async Task DisposeAsyncReturnsWhenTheDisconnectionFailsTheRequest()
    {
        var (session, peripheral) = await Connect(OnClose.FailTheRead);
        await session.Establish();

        var elapsed = await TimeDisposal(session);

        Assert.False(peripheral.ConnectedAtDispose);
        Assert.True(elapsed < SecurePeripheral.CloseTimeout, $"Disposal took {elapsed}.");
    }

    [Fact]
    public async Task DisposeAsyncDoesNotWaitWhenTheDeviceRefusesClose()
    {
        var (session, peripheral) = await Connect(OnClose.Refuse);
        await session.Establish();

        var elapsed = await TimeDisposal(session);

        Assert.Equal([Request.OpOneofCase.Close], peripheral.Requests);
        Assert.True(peripheral.ConnectedAtDispose);
        Assert.True(elapsed < SecurePeripheral.CloseTimeout, $"Disposal took {elapsed}.");
    }

    [Fact]
    public async Task DisposeAsyncWaitsForTheTimeoutWhenTheDeviceStaysConnected()
    {
        var (session, peripheral) = await Connect(OnClose.StayConnected);
        await session.Establish();

        var elapsed = await TimeDisposal(session);

        Assert.True(peripheral.ConnectedAtDispose);
        Assert.True(elapsed >= SecurePeripheral.CloseTimeout - TimerTolerance, $"Disposal took {elapsed}.");
    }

    [Fact]
    public async Task DisposeAsyncSendsNothingBeforeTheHandshake()
    {
        var (session, peripheral) = await Connect(OnClose.Disconnect);

        await session.DisposeAsync();

        Assert.True(peripheral.ConnectedAtDispose);
        Assert.Empty(peripheral.Requests);
    }

    /// <summary>
    /// A cancelled caller leaves its <c>await using</c> block with an <see
    /// cref="OperationCanceledException"/>, and the disposal that follows
    /// takes no token.
    /// </summary>
    [Fact]
    public async Task DisposeAsyncSendsCloseWhenTheCallerWasCancelled()
    {
        using var cancellation = new CancellationTokenSource();

        await Assert.ThrowsAnyAsync<OperationCanceledException>(async () =>
        {
            var (session, _) = await Connect(OnClose.Disconnect);
            await using (session)
            {
                await session.Establish(cancellation.Token);
                await cancellation.CancelAsync();
                await session.Unregister(cancellation.Token);
            }
        });

        var peripheral = _scanner.Created.Single();
        Assert.Equal([Request.OpOneofCase.Close], peripheral.Requests);
        Assert.False(peripheral.ConnectedAtDispose);
    }

    [Fact]
    public async Task DisposeSendsNothing()
    {
        var (session, peripheral) = await Connect(OnClose.Disconnect);
        await session.Establish();

        session.Dispose();

        Assert.True(peripheral.ConnectedAtDispose);
        Assert.Empty(peripheral.Requests);
    }

    /// <summary>A session over a connected <see cref="FakePeripheral"/> whose device serves <c>Close</c> as <paramref name="onClose"/> says.</summary>
    private async Task<(ISecurePeripheral Session, FakePeripheral Peripheral)> Connect(OnClose onClose)
    {
        var security = new LinkSecurity(LinkIdentity.Generate(), PinnedPeerKey: null);
        var session = _scanner.CreateSecurePeripheral(new FakeAdvertisement("AEFFF50F7461F6BC"), new BlueConnectOptions(), NullLogger.Instance, security);
        var peripheral = _scanner.Created.Single();
        peripheral.OnClose = onClose;
        await session.Peripheral.Connect();
        return (session, peripheral);
    }

    private static async Task<TimeSpan> TimeDisposal(ISecurePeripheral session)
    {
        var started = Stopwatch.GetTimestamp();
        await session.DisposeAsync();
        return Stopwatch.GetElapsedTime(started);
    }

    /// <summary>The device's answer to every command but <c>Close</c>: an <c>AckResponse</c>.</summary>
    private static byte[] Acknowledge(byte[] request)
        => new Response { Id = Request.Parser.ParseFrom(request).Id, Ack = new AckResponse() }.ToByteArray();
}
