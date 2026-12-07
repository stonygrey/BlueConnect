// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

namespace StonyGrey.BlueConnect.Core.Tests;

public class ScannerIdentityTests
{
    private const string DeviceId = "DEVICE";
    private const int Low = 0;
    private const int High = 1;
    private const string FirstAddress = "AA:AA:AA:AA:AA:01";
    private const string SecondAddress = "AA:AA:AA:AA:AA:02";

    private static readonly byte[] LowKey = Enumerable.Range(1, 32).Select(i => (byte)i).ToArray();
    private static readonly byte[] HighKey = Enumerable.Range(101, 32).Select(i => (byte)i).ToArray();

    /// <summary>
    /// Verifies that a recognized device seen at a second address keeps its
    /// id and its one cache entry, which moves to the new address.
    /// </summary>
    [Fact]
    public void ARecognizedDeviceKeepsItsEntryAcrossAnAddressChange()
    {
        // Arrange
        using var scanner = new FakeScanner { IdentityKeys = [new IdentityKey(DeviceId, High, HighKey)] };
        var events = new List<ScanState>();
        using var subscription = scanner.Subscribe(events.Add);

        // Act
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));
        scanner.Receive(SecondAddress, Tokens(high: HighKey, nonce: 2));

        // Assert
        var entry = Assert.Single(scanner.Peripherals);
        Assert.Equal(DeviceId, entry.Id);
        Assert.Equal(SecondAddress, entry.PlatformId);
        Assert.Equal([ScanEventType.Added, ScanEventType.Updated], events.Select(e => e.Type));
    }

    /// <summary>
    /// Verifies that a device none of the keys recognizes is listed
    /// under the id the platform reported, once for each address.
    /// </summary>
    [Fact]
    public void AnUnrecognizedDeviceIsKeyedByItsAddress()
    {
        // Arrange
        using var scanner = new FakeScanner { IdentityKeys = [new IdentityKey(DeviceId, High, HighKey)] };

        // Act
        scanner.Receive(FirstAddress, Tokens(high: LowKey, nonce: 1));
        scanner.Receive(SecondAddress, Tokens(high: LowKey, nonce: 2));

        // Assert
        Assert.Equal([FirstAddress, SecondAddress], scanner.Peripherals.Select(a => a.Id).Order());
    }

    /// <summary>
    /// Verifies that a packet without tokens, such as a scan response, is
    /// counted for the device that was recognized at the same address.
    /// </summary>
    [Fact]
    public void APacketWithoutTokensGoesToTheDeviceRecognizedAtItsAddress()
    {
        // Arrange
        using var scanner = new FakeScanner { IdentityKeys = [new IdentityKey(DeviceId, Low, LowKey)] };
        scanner.Receive(FirstAddress, Tokens(low: LowKey, nonce: 1));

        // Act
        var id = scanner.Receive(FirstAddress, tokens: null);

        // Assert
        Assert.Equal(DeviceId, id);
        Assert.Single(scanner.Peripherals);
    }

    /// <summary>
    /// Verifies that when the key is cleared, the device's next
    /// advertisement is listed under its address and the entry under the
    /// device's id is dropped.
    /// </summary>
    [Fact]
    public void ClearingTheKeyReturnsTheDeviceToItsAddress()
    {
        // Arrange
        using var scanner = new FakeScanner { IdentityKeys = [new IdentityKey(DeviceId, High, HighKey)] };
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));

        // Act
        scanner.IdentityKeys = [];
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));

        // Assert
        var entry = Assert.Single(scanner.Peripherals);
        Assert.Equal(FirstAddress, entry.Id);
    }

    /// <summary>
    /// Verifies that when a key is set for a device already listed under its
    /// address, the device's next advertisement is listed under the device's
    /// id and the entry under the address is dropped.
    /// </summary>
    [Fact]
    public void SettingTheKeyMovesTheDeviceToItsId()
    {
        // Arrange
        using var scanner = new FakeScanner();
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));

        // Act
        scanner.IdentityKeys = [new IdentityKey(DeviceId, High, HighKey)];
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));

        // Assert
        var entry = Assert.Single(scanner.Peripherals);
        Assert.Equal(DeviceId, entry.Id);
    }

    /// <summary>
    /// Verifies that a scanner with no keys lists every device under the
    /// id the platform reported.
    /// </summary>
    [Fact]
    public void WithoutKeysTheIdIsThePlatformId()
    {
        // Arrange
        using var scanner = new FakeScanner();

        // Act
        var id = scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));

        // Assert
        Assert.Equal(FirstAddress, id);
    }

    /// <summary>
    /// Verifies that a peripheral reports the advertisement from the
    /// device's new address after the device has changed address, which is
    /// what a connect attempt reads.
    /// </summary>
    [Fact]
    public void APeripheralFollowsItsDeviceToTheNewAddress()
    {
        // Arrange
        using var scanner = new FakeScanner { IdentityKeys = [new IdentityKey(DeviceId, High, HighKey)] };
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));
        using var peripheral = new FakePeripheral(scanner, scanner.Peripherals[0]);

        // Act
        scanner.Receive(SecondAddress, Tokens(high: HighKey, nonce: 2));

        // Assert
        Assert.Equal(SecondAddress, peripheral.Advertisement.PlatformId);
    }

    /// <summary>
    /// Verifies that a subscriber waiting at the first address gets the
    /// advertisement from the second address, and not one from the first
    /// address or from another device.
    /// </summary>
    [Fact]
    public void HeardAtAnotherAddressGivesTheAdvertisementFromTheNewAddress()
    {
        // Arrange
        using var scanner = new FakeScanner { IdentityKeys = [new IdentityKey(DeviceId, High, HighKey)] };
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));
        var heard = new List<IAdvertisement>();
        using var subscription = scanner.HeardElsewhere(DeviceId, FirstAddress).Subscribe(heard.Add);

        // Act
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 2));
        scanner.Receive("AA:AA:AA:AA:AA:03", Tokens(high: LowKey, nonce: 3));
        var before = heard.Count;
        scanner.Receive(SecondAddress, Tokens(high: HighKey, nonce: 4));

        // Assert
        Assert.Equal(0, before);
        Assert.Equal(SecondAddress, Assert.Single(heard).PlatformId);
    }

    /// <summary>
    /// Verifies that a device that changed address before the subscription
    /// is reported from the cache.
    /// </summary>
    [Fact]
    public void HeardAtAnotherAddressReadsTheCacheFirst()
    {
        // Arrange
        using var scanner = new FakeScanner { IdentityKeys = [new IdentityKey(DeviceId, High, HighKey)] };
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));
        scanner.Receive(SecondAddress, Tokens(high: HighKey, nonce: 2));
        var heard = new List<IAdvertisement>();

        // Act
        using var subscription = scanner.HeardElsewhere(DeviceId, FirstAddress).Subscribe(heard.Add);

        // Assert
        Assert.Equal(SecondAddress, Assert.Single(heard).PlatformId);
    }

    /// <summary>
    /// Verifies that a connect which is pending at an address the device has
    /// left is aborted when the device is heard at a second address, and that
    /// the connect is then made to the second address.
    /// </summary>
    [Fact]
    public async Task APendingConnectMovesToTheNewAddress()
    {
        // Arrange
        using var scanner = new FakeScanner { IdentityKeys = [new IdentityKey(DeviceId, High, HighKey)] };
        scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));
        await using var peripheral = new FakePeripheral(scanner, scanner.Peripherals[0]) { Unreachable = FirstAddress };

        // Act
        var connect = peripheral.Connect();
        var pending = !connect.IsCompleted;
        scanner.Receive(SecondAddress, Tokens(high: HighKey, nonce: 2));
        await connect.WaitAsync(TimeSpan.FromSeconds(5));

        // Assert
        Assert.True(pending);
        Assert.Equal([FirstAddress, SecondAddress], peripheral.Attempts);
        Assert.Equal(1, peripheral.Aborts);
        Assert.True(peripheral.IsConnected);
    }

    /// <summary>
    /// Verifies that a device is recognized by the token of either slot,
    /// and only when the token is in the slot its key was given for.
    /// </summary>
    [Fact]
    public void ADeviceIsRecognizedByEitherSlot()
    {
        // Arrange
        using var scanner = new FakeScanner
        {
            IdentityKeys = [new IdentityKey(DeviceId, Low, LowKey), new IdentityKey(DeviceId, High, HighKey)],
        };

        // Act
        var byLow = scanner.Receive("AA:AA:AA:AA:AA:01", Tokens(low: LowKey, nonce: 1));
        var byHigh = scanner.Receive("AA:AA:AA:AA:AA:02", Tokens(high: HighKey, nonce: 1));
        var wrongSlot = scanner.Receive("AA:AA:AA:AA:AA:03", Tokens(low: HighKey, high: LowKey, nonce: 1));

        // Assert
        Assert.Equal(DeviceId, byLow);
        Assert.Equal(DeviceId, byHigh);
        Assert.Equal("AA:AA:AA:AA:AA:03", wrongSlot);
    }

    /// <summary>
    /// Verifies that two registered devices are each listed under their own id.
    /// </summary>
    [Fact]
    public void TwoRegisteredDevicesKeepTheirOwnIds()
    {
        // Arrange
        using var scanner = new FakeScanner
        {
            IdentityKeys = [new IdentityKey("FIRST", High, HighKey), new IdentityKey("SECOND", High, LowKey)],
        };

        // Act
        var first = scanner.Receive(FirstAddress, Tokens(high: HighKey, nonce: 1));
        var second = scanner.Receive(SecondAddress, Tokens(high: LowKey, nonce: 1));

        // Assert
        Assert.Equal("FIRST", first);
        Assert.Equal("SECOND", second);
        Assert.Equal(2, scanner.Peripherals.Count);
    }

    /// <summary>
    /// Verifies that the device id depends only on the device's public key,
    /// so that every tier and every client derives the same one.
    /// </summary>
    [Fact]
    public void TheDeviceIdComesFromTheDevicePublicKey()
    {
        // Arrange
        var key = LinkIdentity.Generate().StaticPublicKey;
        var other = LinkIdentity.Generate().StaticPublicKey;

        // Act
        var id = AdvertisingIdentity.DeviceId(key);

        // Assert
        Assert.Equal(16, id.Length);
        Assert.Equal(id, AdvertisingIdentity.DeviceId(key));
        Assert.NotEqual(id, AdvertisingIdentity.DeviceId(other));
    }

    /// <summary>
    /// The identity tokens a device would advertise: a valid token in each
    /// slot a key is given for, and zeros in the other.
    /// </summary>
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

    private sealed class FakeScanner()
        : ScannerBase(Microsoft.Extensions.Options.Options.Create(new BlueConnectOptions()), NullLogger.Instance)
    {
        public BlueConnectOptions OptionsForTests => Options;

        /// <summary>
        /// Stands in for a platform callback: one packet from an address,
        /// with manufacturer data when <paramref name="tokens"/> is given.
        /// Returns the id the packet was filed under.
        /// </summary>
        public string Receive(string platformId, byte[]? tokens)
        {
            AdvertisedState? state = tokens is null ? null : new AdvertisedState(true, tokens);
            var id = Identify(platformId, state);
            var kept = TryGetCached(id, out var previous) ? previous.IdentityTokens : default;
            Upsert(new Ad(id, platformId, tokens ?? kept));
            return id;
        }

        public IObservable<IAdvertisement> HeardElsewhere(string id, string platformId) => HeardAtAnotherAddress(id, platformId);

        public override (int MinDbm, int MaxDbm) RssiLimits => (-127, 20);
        public override bool IsScanning => false;
        public override Task Start(CancellationToken cancellationToken = default) => Task.CompletedTask;
        public override IPeripheral CreatePeripheral(IAdvertisement advertisement) => throw new NotSupportedException();
    }

    /// <summary>
    /// A peripheral whose connect to <see cref="Unreachable"/> stays pending
    /// until it is cancelled, and whose connect to any other address succeeds
    /// at once.
    /// </summary>
    private sealed class FakePeripheral(FakeScanner scanner, IAdvertisement advertisement)
        : PeripheralBase(scanner, advertisement, scanner.OptionsForTests)
    {
        public string? Unreachable { get; init; }

        /// <summary>The address of each connect, in order.</summary>
        public List<string> Attempts { get; } = [];

        public int Aborts { get; private set; }

        public override int MTU => 20;

        protected override Task ConnectCore(CancellationToken cancellationToken)
        {
            var address = Advertisement.PlatformId;
            Attempts.Add(address);
            return address == Unreachable ? Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken) : Task.CompletedTask;
        }

        protected override Task DisconnectCore(CancellationToken cancellationToken) => Task.CompletedTask;
        protected override Task WriteChunk(byte[] chunk, bool acknowledged, CancellationToken cancellationToken) => Task.CompletedTask;
        protected override void AbortConnect() => Aborts++;
    }

    private sealed record Ad(string Id, string PlatformId, ReadOnlyMemory<byte> IdentityTokens) : IAdvertisement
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
