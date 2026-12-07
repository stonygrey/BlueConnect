// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Buffers.Binary;
using System.Reactive.Linq;
using System.Reactive.Threading.Tasks;

using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

using Zaffre.Services;
using Zaffre.Services.Abstractions;

namespace Zaffre.Core.Tests;

/// <summary>
/// <see cref="FirmwareUpdateState.Failure"/> as <see
/// cref="FirmwareUpdateService.Update"/> sets it. No test here sends an image:
/// each update ends before its first MCUmgr frame, because <see
/// cref="FakePeripheral"/> answers no command.
/// </summary>
public class FirmwareUpdateServiceTests
{
    private const string DeviceId = "AEFFF50F7461F6BC";

    private static readonly TimeSpan Wait = TimeSpan.FromSeconds(10);

    private readonly FakeScanner _scanner = new();
    private readonly FakeCredentials _credentials = new();
    private readonly SessionService _sessions;
    private readonly FirmwareUpdateService _updates;

    public FirmwareUpdateServiceTests()
    {
        var options = Options.Create(new BlueConnectOptions());
        _sessions = new SessionService(_scanner, options, NullLogger<SessionService>.Instance);
        _updates = new FirmwareUpdateService(_scanner, _credentials, _sessions, options, NullLogger<FirmwareUpdateService>.Instance);
        _updates.ChooseImage("test.signed.bin", SignedImage(1, 2, 3));
    }

    [Fact]
    public void ChooseImageReadsTheVersion()
    {
        Assert.Equal("test.signed.bin", _updates.State.ImageName);
        Assert.Equal("1.2.3", _updates.State.ImageVersion);
        Assert.Null(_updates.State.Failure);
    }

    [Fact]
    public async Task AFailedUpdateSetsFailureAndStatus()
    {
        _credentials.LinkSecurity = _ => Task.FromException<LinkSecurity>(new InvalidOperationException("No registration."));

        await _updates.Update(DeviceId).WaitAsync(Wait);

        // NoiseMcuMgrTransport throws McuMgrTransportException in place of
        // the InvalidOperationException, which McuMgrClient 0.1.0 would
        // report as a reply whose CBOR body could not be read.
        var failure = Assert.IsType<McuMgrTransportException>(_updates.State.Failure);
        Assert.Equal("No registration.", failure.Message);
        Assert.IsType<InvalidOperationException>(failure.InnerException);
        Assert.Equal("Failed: No registration.", _updates.State.Status);
        Assert.False(_updates.State.IsRunning);
        Assert.Null(_updates.State.Progress);
    }

    [Fact]
    public async Task TheNextUpdateClearsFailureWhenItStarts()
    {
        _credentials.LinkSecurity = _ => Task.FromException<LinkSecurity>(new InvalidOperationException("No registration."));
        await _updates.Update(DeviceId).WaitAsync(Wait);
        Assert.NotNull(_updates.State.Failure);

        // The second update waits in GetLinkSecurity until it is canceled, so
        // the state it published at its start can be read while it runs.
        _credentials.LinkSecurity = async cancellationToken =>
        {
            await Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken);
            throw new InvalidOperationException();
        };
        var running = _updates.Where(s => s.IsRunning).FirstAsync().ToTask();
        var update = _updates.Update(DeviceId);
        var started = await running.WaitAsync(Wait);

        Assert.Null(started.Failure);
        Assert.Equal("Starting", started.Status);

        _updates.Cancel();
        await update.WaitAsync(Wait);

        Assert.Null(_updates.State.Failure);
        Assert.Equal("Canceled", _updates.State.Status);
        Assert.False(_updates.State.IsRunning);
    }

    [Fact]
    public async Task AnUpdateInALowSessionFailsWithoutClosingTheSession()
    {
        await _sessions
            .Open(new FakeAdvertisement(DeviceId), RegistrationRole.Low, new LinkSecurity(LinkIdentity.Generate(), PinnedPeerKey: null))
            .WaitAsync(Wait);

        await _updates.Update(DeviceId).WaitAsync(Wait);

        var failure = Assert.IsType<McuMgrTransportException>(_updates.State.Failure);
        Assert.Equal("The open session is low privilege. Disconnect, and MCUmgr opens a high privilege session.", failure.Message);
        Assert.Equal("Failed: The open session is low privilege. Disconnect, and MCUmgr opens a high privilege session.", _updates.State.Status);
        Assert.Equal(new SessionState(DeviceId, RegistrationRole.Low), _sessions.State);
    }

    /// <summary>
    /// The smallest file <c>McuMgrImage.Parse</c> accepts: an MCUboot header
    /// with the version, no image body, and a TLV area that holds a SHA-256
    /// entry.
    /// </summary>
    private static byte[] SignedImage(byte major, byte minor, ushort revision)
    {
        const int headerLength = 32;
        const int hashLength = 32;
        var data = new byte[headerLength + 4 + 4 + hashLength];
        BinaryPrimitives.WriteUInt32LittleEndian(data, 0x96f3b83d);
        BinaryPrimitives.WriteUInt16LittleEndian(data.AsSpan(8), headerLength);
        data[20] = major;
        data[21] = minor;
        BinaryPrimitives.WriteUInt16LittleEndian(data.AsSpan(22), revision);

        var area = data.AsSpan(headerLength);
        BinaryPrimitives.WriteUInt16LittleEndian(area, 0x6907);
        BinaryPrimitives.WriteUInt16LittleEndian(area[2..], 4 + 4 + hashLength);
        BinaryPrimitives.WriteUInt16LittleEndian(area[4..], 0x10);
        BinaryPrimitives.WriteUInt16LittleEndian(area[6..], hashLength);
        return data;
    }
}
