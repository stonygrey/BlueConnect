// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;


public enum ScanEventType
{
    Added,
    Updated,
    Expired,
}

public record struct ScanState(ScanEventType Type, IAdvertisement Advertisement);

public interface IScanner : IObservable<ScanState>, IDisposable, IAsyncDisposable
{
    IReadOnlyList<IAdvertisement> Peripherals { get; }

    /// <summary>
    /// The token keys of the devices this client is registered with. The device's
    /// address changes and no bond exists to resolve it, so the scanner
    /// recognizes the device from the tokens in its advertisement.
    ///
    /// A device whose token matches a key is listed under that key's <see
    /// cref="IdentityKey.DeviceId"/> at every address. Any other device is
    /// listed under the id the platform reports. The application sets the whole
    /// list whenever a registration is added or removed.
    /// </summary>
    IReadOnlyList<IdentityKey> IdentityKeys { get; set; }

    (int MinDbm, int MaxDbm) RssiLimits { get; }

    bool IsScanning { get; }

    Task Start(CancellationToken cancellationToken = default);

    IPeripheral CreatePeripheral(IAdvertisement advertisement);

    Task<IAdvertisement> ScanForDevice(Predicate<IAdvertisement> predicate, int timeoutSeconds = BlueConnectConstants.ScannerExpirationSeconds, bool skipCache = false, CancellationToken cancellationToken = default);
}
