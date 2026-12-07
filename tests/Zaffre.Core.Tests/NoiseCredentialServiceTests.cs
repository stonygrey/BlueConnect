// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Collections.Concurrent;
using System.Security.Cryptography;

using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

using Zaffre.Services;
using Zaffre.Services.Abstractions;

namespace Zaffre.Core.Tests;

/// <summary>
/// The name <see cref="NoiseCredentialService.RememberDeviceName"/> stores,
/// what <see cref="NoiseCredentialService.FindDevice"/> throws for a device
/// that does not advertise, and what <see cref="NoiseCredentialService.Unregister"/>
/// clears and returns when the device is not reached. <see cref="FakeScanner.ScanForDevice"/> throws
/// <see cref="TimeoutException"/> at once, so no test waits.
/// </summary>
public sealed class NoiseCredentialServiceTests : IDisposable
{
    private readonly FakeScanner _scanner = new();
    private readonly DirectoryInfo _folder = Directory.CreateTempSubdirectory("zaffre-core-tests-");
    private readonly NoiseCredentialService _credentials;

    public NoiseCredentialServiceTests()
    {
        var options = Options.Create(new BlueConnectOptions());
        _credentials = new NoiseCredentialService(
            _scanner,
            new SessionService(_scanner, options, NullLogger<SessionService>.Instance),
            new MemoryStore(),
            new DataFolder(_folder.FullName),
            options,
            NullLogger<NoiseCredentialService>.Instance);
    }

    public void Dispose()
    {
        _credentials.Dispose();
        _folder.Delete(recursive: true);
    }

    [Fact]
    public async Task FindDeviceNamesARegisteredDeviceThatIsNotAdvertising()
    {
        var id = await _credentials.StorePayload(RegistrationRole.High, new NoiseQrPayload(Tier.High, Key(), Key(), "7030"));

        var ex = await Assert.ThrowsAsync<DeviceNotAdvertisingException>(() => _credentials.FindDevice(id));

        Assert.Equal($"{ProductConstants.DeviceName} 7030", ex.DeviceName);
        Assert.Equal(
            $"{ProductConstants.DeviceName} 7030 is not advertising to this app. It may be out of range, or it may have been reset. To register again, unregister on the Security page first.",
            ex.Message);
        Assert.IsType<TimeoutException>(ex.InnerException);
    }

    [Fact]
    public async Task FindDeviceThrowsTheTransportExceptionForADeviceThatIsNotRegistered()
    {
        var ex = await Assert.ThrowsAsync<BleTransportException>(() => _credentials.FindDevice("0000000000000000"));

        Assert.Equal("The device is no longer advertising.", ex.Message);
    }

    [Fact]
    public async Task RememberDeviceNameKeepsTheStoredNameWhenTheNewNameHasNoSerialNumber()
    {
        var id = await _credentials.StorePayload(RegistrationRole.Low, new NoiseQrPayload(Tier.Low, Key(), Key(), $"{ProductConstants.DeviceName} 7030"));

        await _credentials.RememberDeviceName(id, BlueConnectConstants.AnonymousDeviceName);
        Assert.Equal($"{ProductConstants.DeviceName} 7030", _credentials.State.Find(id)!.Name);

        await _credentials.RememberDeviceName(id, string.Empty);
        Assert.Equal($"{ProductConstants.DeviceName} 7030", _credentials.State.Find(id)!.Name);
    }

    [Fact]
    public async Task RememberDeviceNameStoresANameThatHasASerialNumber()
    {
        var id = await _credentials.StorePayload(RegistrationRole.Low, new NoiseQrPayload(Tier.Low, Key(), Key(), $"{ProductConstants.DeviceName} 7030"));

        await _credentials.RememberDeviceName(id, $"{ProductConstants.DeviceName} 0042");

        Assert.Equal($"{ProductConstants.DeviceName} 0042", _credentials.State.Find(id)!.Name);
    }

    [Fact]
    public async Task ARecordReplacesAnotherRecordWithItsSerialNumber()
    {
        var before = await _credentials.StorePayload(RegistrationRole.Low, new NoiseQrPayload(Tier.Low, Key(), Key(), $"{ProductConstants.DeviceName} 7030"));
        var other = await _credentials.StorePayload(RegistrationRole.Low, new NoiseQrPayload(Tier.Low, Key(), Key(), $"{ProductConstants.DeviceName} 0042"));

        var after = await _credentials.StorePayload(RegistrationRole.High, new NoiseQrPayload(Tier.High, Key(), Key(), $"{ProductConstants.DeviceName} 7030"));

        Assert.Null(_credentials.State.Find(before));
        Assert.NotNull(_credentials.State.Find(other));
        Assert.Equal($"{ProductConstants.DeviceName} 7030", _credentials.State.Find(after)!.Name);
    }

    [Fact]
    public async Task RememberDeviceNameRemovesAnotherRecordWithThatSerialNumber()
    {
        var before = await _credentials.StorePayload(RegistrationRole.Low, new NoiseQrPayload(Tier.Low, Key(), Key(), $"{ProductConstants.DeviceName} 7030"));
        var after = await _credentials.StorePayload(RegistrationRole.Low, new NoiseQrPayload(Tier.Low, Key(), Key(), $"{ProductConstants.DeviceName} 0042"));

        await _credentials.RememberDeviceName(after, $"{ProductConstants.DeviceName} 7030");

        Assert.Null(_credentials.State.Find(before));
        Assert.Equal($"{ProductConstants.DeviceName} 7030", _credentials.State.Find(after)!.Name);
    }

    [Fact]
    public async Task UnregisterClearsTheLocalRegistrationAndReturnsFalseWhenTheDeviceIsNotReached()
    {
        var deviceKey = Key();
        var id = await _credentials.StorePayload(RegistrationRole.Low, new NoiseQrPayload(Tier.Low, Key(), deviceKey, $"{ProductConstants.DeviceName} 7030"));
        await _credentials.StorePayload(RegistrationRole.High, new NoiseQrPayload(Tier.High, Key(), deviceKey, $"{ProductConstants.DeviceName} 7030"));

        var reached = await _credentials.Unregister(id, RegistrationRole.Low);

        Assert.False(reached);
        Assert.Empty(_scanner.Created);
        var device = _credentials.State.Find(id)!;
        Assert.False(device.Low.IsRegistered);
        Assert.True(device.High.IsRegistered);
    }

    private static byte[] Key()
    {
        var key = RandomNumberGenerator.GetBytes(32);
        key[0] |= 1;
        return key;
    }

    private sealed class MemoryStore : IDeviceRegistrationStore
    {
        private readonly ConcurrentDictionary<string, string> _values = new();

        public Task<string?> GetAsync(string key) => Task.FromResult(_values.GetValueOrDefault(key));

        public Task SetAsync(string key, string value)
        {
            _values[key] = value;
            return Task.CompletedTask;
        }

        public void Remove(string key) => _values.TryRemove(key, out _);
    }
}
