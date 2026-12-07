// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Microsoft.Extensions.Logging.Abstractions;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

namespace StonyGrey.BlueConnect.Core.Tests;

public class ScannerTrackingTests
{
    private const string DeviceId = "DEVICE";
    private const string FirstAddress = "AA:AA:AA:AA:AA:01";
    private const string SecondAddress = "AA:AA:AA:AA:AA:02";

    private static readonly byte[] LowKey = Enumerable.Range(1, 32).Select(i => (byte)i).ToArray();
    private static readonly byte[] HighKey = Enumerable.Range(101, 32).Select(i => (byte)i).ToArray();

    /// <summary>Verifies that every packet merged into an entry is counted, and that the first one sets the time the entry was first seen.</summary>
    [Fact]
    public void EachPacketIsCounted()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock);
        var start = clock.Now;

        // Act
        for (var i = 0; i < 5; i++)
        {
            scanner.Receive(FirstAddress, status: 0x22);
            clock.Advance(TimeSpan.FromMilliseconds(100));
        }

        // Assert
        var track = Assert.Single(scanner.Peripherals).Track;
        Assert.Equal(5, track.PacketCount);
        Assert.Equal(start, track.FirstSeen);
        Assert.Equal(start, track.AddressSince);
        Assert.Equal(1, track.AddressesSeen);
    }

    /// <summary>
    /// Verifies that the interval is absent after one packet, and is then the
    /// median of the gaps, so that one late packet does not move it.
    /// </summary>
    [Fact]
    public void TheIntervalIsTheMedianGap()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock);

        // Act
        scanner.Receive(FirstAddress, status: 0x22);
        var first = Assert.Single(scanner.Peripherals).Track.Interval;
        foreach (var gap in new[] { 100, 100, 900, 110, 100 })
        {
            clock.Advance(TimeSpan.FromMilliseconds(gap));
            scanner.Receive(FirstAddress, status: 0x22);
        }

        // Assert
        Assert.Null(first);
        Assert.Equal(TimeSpan.FromMilliseconds(100), Assert.Single(scanner.Peripherals).Track.Interval);
    }

    /// <summary>Verifies that the interval is the median of the last 32 gaps only.</summary>
    [Fact]
    public void TheIntervalForgetsOldGaps()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock);
        scanner.Receive(FirstAddress, status: 0x22);

        // Act
        for (var i = 0; i < 40; i++)
        {
            clock.Advance(TimeSpan.FromMilliseconds(500));
            scanner.Receive(FirstAddress, status: 0x22);
        }

        for (var i = 0; i < 32; i++)
        {
            clock.Advance(TimeSpan.FromMilliseconds(50));
            scanner.Receive(FirstAddress, status: 0x22);
        }

        // Assert
        Assert.Equal(TimeSpan.FromMilliseconds(50), Assert.Single(scanner.Peripherals).Track.Interval);
    }

    /// <summary>Verifies that a separate scan response is counted as a packet and left out of the interval.</summary>
    [Fact]
    public void AScanResponseIsNotAGap()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock);
        var scanResponse = new PacketDetails { IsScanResponse = true };

        // Act
        for (var i = 0; i < 4; i++)
        {
            scanner.Receive(FirstAddress, status: 0x22);
            clock.Advance(TimeSpan.FromMilliseconds(1));
            scanner.Receive(FirstAddress, status: null, details: scanResponse);
            clock.Advance(TimeSpan.FromMilliseconds(99));
        }

        // Assert
        var track = Assert.Single(scanner.Peripherals).Track;
        Assert.Equal(8, track.PacketCount);
        Assert.Equal(TimeSpan.FromMilliseconds(100), track.Interval);
    }

    /// <summary>
    /// Verifies that the gaps that span missed advertising events are left
    /// out of the interval. The device advertises every 105 ms and is
    /// received at 1, 2, 2, 3, 1, and 2 intervals apart, so the median of all
    /// six gaps would be 210 ms.
    /// </summary>
    [Fact]
    public void TheIntervalLeavesOutMissedAdvertisingEvents()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock);
        scanner.Receive(FirstAddress, status: 0x22);

        // Act
        foreach (var gap in new[] { 105, 210, 210, 315, 105, 210 })
        {
            clock.Advance(TimeSpan.FromMilliseconds(gap));
            scanner.Receive(FirstAddress, status: 0x22);
        }

        // Assert
        Assert.Equal(TimeSpan.FromMilliseconds(105), Assert.Single(scanner.Peripherals).Track.Interval);
    }

    /// <summary>
    /// Verifies that one gap shorter than the interval does not set it. The
    /// base gap is the second of the nine sorted gaps, 105 ms, so the 40 ms
    /// gap is not the base.
    /// </summary>
    [Fact]
    public void OneShortGapDoesNotSetTheInterval()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock);
        scanner.Receive(FirstAddress, status: 0x22);

        // Act
        foreach (var gap in new[] { 40, 105, 210, 105, 105, 210, 105, 105, 105 })
        {
            clock.Advance(TimeSpan.FromMilliseconds(gap));
            scanner.Receive(FirstAddress, status: 0x22);
        }

        // Assert
        Assert.Equal(TimeSpan.FromMilliseconds(105), Assert.Single(scanner.Peripherals).Track.Interval);
    }

    /// <summary>
    /// Verifies that a packet received less than 20 ms after the start of an
    /// advertising event is counted and adds no gap, as CoreBluetooth reports
    /// a scan response without marking it.
    /// </summary>
    [Fact]
    public void APacketCloseToTheEventStartIsPartOfTheEvent()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock);

        // Act
        foreach (var gap in new[] { 0, 2, 98, 2, 104, 2 })
        {
            clock.Advance(TimeSpan.FromMilliseconds(gap));
            scanner.Receive(FirstAddress, status: 0x22);
        }

        // Assert
        var track = Assert.Single(scanner.Peripherals).Track;
        Assert.Equal(6, track.PacketCount);
        Assert.Equal(TimeSpan.FromMilliseconds(103), track.Interval);
    }

    /// <summary>
    /// Verifies that a recognized device's address change resets the time at
    /// the address and counts the new address, and that the entry keeps its
    /// first-seen time and its packet count.
    /// </summary>
    [Fact]
    public void AnAddressChangeResetsTheAddressAge()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock) { IdentityKeys = [new IdentityKey(DeviceId, 1, HighKey)] };
        var start = clock.Now;
        scanner.Receive(FirstAddress, status: 0x22, tokens: Tokens(high: HighKey, nonce: 1));
        clock.Advance(TimeSpan.FromSeconds(10));

        // Act
        scanner.Receive(SecondAddress, status: 0x22, tokens: Tokens(high: HighKey, nonce: 2));
        clock.Advance(TimeSpan.FromSeconds(1));
        scanner.Receive(SecondAddress, status: 0x22, tokens: Tokens(high: HighKey, nonce: 2));
        clock.Advance(TimeSpan.FromSeconds(1));
        scanner.Receive(FirstAddress, status: 0x22, tokens: Tokens(high: HighKey, nonce: 3));

        // Assert
        var track = Assert.Single(scanner.Peripherals).Track;
        Assert.Equal(4, track.PacketCount);
        Assert.Equal(start, track.FirstSeen);
        Assert.Equal(start + TimeSpan.FromSeconds(12), track.AddressSince);
        Assert.Equal(2, track.AddressesSeen);
    }

    /// <summary>
    /// Verifies that each slot's flag is set only when a key for that slot and
    /// this entry's id verifies the token, and that a packet without
    /// manufacturer data keeps the flags and the status byte.
    /// </summary>
    [Fact]
    public void TheTokenMatchesArePerSlot()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock)
        {
            IdentityKeys = [new IdentityKey(DeviceId, 0, LowKey), new IdentityKey(DeviceId, 1, HighKey), new IdentityKey("OTHER", 0, HighKey)],
        };

        // Act
        scanner.Receive(FirstAddress, status: 0x22, tokens: Tokens(high: HighKey, nonce: 1));
        var high = Assert.Single(scanner.Peripherals).Track;
        scanner.Receive(FirstAddress, status: 0x23, tokens: Tokens(low: LowKey, high: HighKey, nonce: 2));
        var both = Assert.Single(scanner.Peripherals).Track;
        scanner.Receive(FirstAddress, status: null);
        var kept = Assert.Single(scanner.Peripherals).Track;

        // Assert
        Assert.Equal((false, true, (byte?)0x22), (high.LowTokenMatches, high.HighTokenMatches, high.Status));
        Assert.Equal((true, true, (byte?)0x23), (both.LowTokenMatches, both.HighTokenMatches, both.Status));
        Assert.Equal((true, true, (byte?)0x23, (byte?)1), (kept.LowTokenMatches, kept.HighTokenMatches, kept.Status, kept.FormatVersion));
    }

    /// <summary>
    /// Verifies that the packet details are kept from the last packet that
    /// supplied each one, and that a joined record replaces the two parts.
    /// </summary>
    [Fact]
    public void PacketDetailsAreKeptFromTheLastPacketThatHadThem()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock);
        ReadOnlyMemory<byte> data = AdStructuresTests.AdvertisingData;
        ReadOnlyMemory<byte> response = AdStructuresTests.ScanResponse;

        // Act
        scanner.Receive(FirstAddress, status: 0x22, details: new PacketDetails { AdvertisingData = data, IsLegacy = true, PrimaryPhy = 1 });
        scanner.Receive(FirstAddress, status: null, details: new PacketDetails { ScanResponse = response, IsScanResponse = true });
        var parts = Assert.Single(scanner.Peripherals).Track.Packet;
        scanner.Receive(FirstAddress, status: 0x22, details: new PacketDetails { JoinedRecord = data });
        var joined = Assert.Single(scanner.Peripherals).Track.Packet;

        // Assert
        Assert.Equal(25, parts.AdvertisingData?.Length);
        Assert.Equal(18, parts.ScanResponse?.Length);
        Assert.Equal((true, 1), (parts.IsLegacy, parts.PrimaryPhy));
        Assert.Null(joined.AdvertisingData);
        Assert.Null(joined.ScanResponse);
        Assert.Equal(25, joined.JoinedRecord?.Length);
        Assert.Equal((true, 1), (joined.IsLegacy, joined.PrimaryPhy));
    }

    /// <summary>
    /// Verifies that an entry that is dropped and seen again starts from
    /// zero: here the entry under the address is dropped when the key for
    /// the device is set.
    /// </summary>
    [Fact]
    public void ANewEntryStartsFromZero()
    {
        // Arrange
        var clock = new ManualClock();
        using var scanner = new FakeScanner(clock);
        scanner.Receive(FirstAddress, status: 0x22, tokens: Tokens(high: HighKey, nonce: 1));
        scanner.Receive(FirstAddress, status: 0x22, tokens: Tokens(high: HighKey, nonce: 1));

        // Act
        scanner.IdentityKeys = [new IdentityKey(DeviceId, 1, HighKey)];
        scanner.Receive(FirstAddress, status: 0x22, tokens: Tokens(high: HighKey, nonce: 1));

        // Assert
        var entry = Assert.Single(scanner.Peripherals);
        Assert.Equal(DeviceId, entry.Id);
        Assert.Equal(1, entry.Track.PacketCount);
        Assert.True(entry.Track.HighTokenMatches);
    }

    private static byte[] Tokens(byte[]? low = null, byte[]? high = null, byte nonce = 0)
    {
        var tokens = new byte[2 * BlueConnectConstants.IdentityTokenLength];
        byte[] n = [nonce, 0, 0, 0];
        if (low is not null)
        {
            AdvertisingIdentity.CreateToken(low, n).CopyTo(tokens, 0);
        }

        if (high is not null)
        {
            AdvertisingIdentity.CreateToken(high, n).CopyTo(tokens, BlueConnectConstants.IdentityTokenLength);
        }

        return tokens;
    }

    private sealed class ManualClock : TimeProvider
    {
        public DateTimeOffset Now { get; private set; } = new(2026, 12, 2, 12, 0, 0, TimeSpan.Zero);

        public void Advance(TimeSpan by) => Now += by;

        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class FakeScanner(TimeProvider clock)
        : ScannerBase(Microsoft.Extensions.Options.Options.Create(new BlueConnectOptions()), NullLogger.Instance, clock)
    {
        /// <summary>
        /// Stands in for a platform callback: one packet from an address, with
        /// manufacturer data when <paramref name="status"/> is given.
        /// </summary>
        public void Receive(string platformId, byte? status, byte[]? tokens = null, PacketDetails? details = null)
        {
            AdvertisedState? state = status is { } s
                ? AdvertisedState.Parse([s, BlueConnectConstants.AdvertisementFormatVersion, .. tokens ?? new byte[16]])
                : null;
            var id = Identify(platformId, state);
            var track = Observe(id, platformId, state, details);
            Upsert(new Ad(id, platformId, state?.IdentityTokens ?? default, track));
        }

        public override (int MinDbm, int MaxDbm) RssiLimits => (-127, 20);
        public override bool IsScanning => false;
        public override Task Start(CancellationToken cancellationToken = default) => Task.CompletedTask;
        public override IPeripheral CreatePeripheral(IAdvertisement advertisement) => throw new NotSupportedException();
    }

    private sealed record Ad(string Id, string PlatformId, ReadOnlyMemory<byte> IdentityTokens, AdvertisementTrack Track) : IAdvertisement
    {
        public string LocalName => "fake";
        public bool IsConnectable => true;
        public bool IsSecured => true;
        public int Model => 0;
        public Rssi Rssi => new(-50, -50, -50);
        public DateTimeOffset Timestamp { get; } = DateTimeOffset.Now;
        public bool Equals(IAdvertisement? other) => other?.Id == Id;
    }
}
