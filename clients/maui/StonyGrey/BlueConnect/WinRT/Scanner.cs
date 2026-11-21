// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Collections.Concurrent;

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Core;

using Windows.Devices.Bluetooth.Advertisement;

namespace StonyGrey.BlueConnect.WinRT;

/// <summary>
/// WinRT scanner over <see cref="BluetoothLEAdvertisementWatcher"/>.
///
/// The watcher runs unfiltered. The firmware puts the manufacturer data in the
/// advertisement and the service UUID in the scan response, and Windows reports
/// the two as separate packets. A service UUID filter would pass only the scan
/// responses, which carry no pairing state or tokens.
/// </summary>
public class Scanner : ScannerBase
{
    private readonly BluetoothLEAdvertisementWatcher _watcher;
    private readonly ConcurrentDictionary<string, Advertisement> _pending = new();

    public Scanner(IOptions<BlueConnectOptions> options, ILogger<Scanner> logger)
        : base(options, logger)
    {
        _watcher = new BluetoothLEAdvertisementWatcher
        {
            ScanningMode = BluetoothLEScanningMode.Active,
        };

        _watcher.Received += OnReceived;

        // BluetoothLEAdvertisementWatcher.ScanParameters is in the Windows 11 24H2
        // SDK (10.0.26100); an older OS keeps the default scan.
        if (OperatingSystem.IsWindowsVersionAtLeast(10, 0, 26100))
        {
            _watcher.ScanParameters = BluetoothLEAdvertisementScanParameters.LowLatency();
        }
    }

    /// <summary>
    /// The signal strength Windows reports in its out-of-range notification
    /// (see <see cref="OnReceived"/> for the references).
    /// </summary>
    private const int OutOfRangeDbm = -127;

    public override (int MinDbm, int MaxDbm) RssiLimits => (-127, 20);

    public override bool IsScanning => _watcher.Status == BluetoothLEAdvertisementWatcherStatus.Started;

    /// <summary>
    /// Begins scanning. Unlike CoreBluetooth there is no power-on wait; the
    /// watcher aborts (asynchronously) if the radio is unavailable.
    /// </summary>
    public override Task Start(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(IsDisposed, this);

        if (_watcher.Status == BluetoothLEAdvertisementWatcherStatus.Started)
        {
            return Task.CompletedTask;
        }

        _watcher.Start();

        return _watcher.Status == BluetoothLEAdvertisementWatcherStatus.Aborted
            ? Task.FromException(new BleTransportException("Bluetooth is unavailable: the advertisement watcher aborted."))
            : Task.CompletedTask;
    }

    public override IPeripheral CreatePeripheral(IAdvertisement advertisement)
        => TryGetCached(advertisement.Id, out var cached) && cached is Advertisement winrt
            ? new Peripheral(this, winrt, Options)
            : throw new InvalidOperationException($"'{advertisement.LocalName}' ({advertisement.Id}) is no longer in the scan cache.");

    protected override void ReleaseCore()
    {
        _watcher.Received -= OnReceived;
        if (_watcher.Status == BluetoothLEAdvertisementWatcherStatus.Started)
        {
            _watcher.Stop();
        }
    }

    private void OnReceived(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementReceivedEventArgs args)
    {
        var platformId = FormatMac(args.BluetoothAddress);
        var name = string.IsNullOrEmpty(args.Advertisement.LocalName)
            ? string.Empty
            : BlueConnectConstants.DisplayName(args.Advertisement.LocalName);
        var hasService = args.Advertisement.ServiceUuids.Contains(Options.ServiceUuid);
        var connectable = args.IsConnectable;
        var dbm = args.RawSignalStrengthInDBm;
        var now = DateTimeOffset.Now;

        // This event is not an advertisement. When an address has been silent
        // for 60 s, Windows raises one more event for it at -127 dBm. Counting
        // it as a sighting would bring a device back into the list a minute
        // after it left.
        //
        // https://learn.microsoft.com/en-us/uwp/api/windows.devices.bluetooth.bluetoothsignalstrengthfilter.outofrangetimeout
        if (dbm <= OutOfRangeDbm)
        {
            return;
        }

        // The manufacturer data holds the status byte and the identity
        // tokens. A packet without it leaves the last values in place.
        AdvertisedState? state = null;
        foreach (var manufacturerData in args.Advertisement.ManufacturerData)
        {
            if (manufacturerData.CompanyId == Options.ManufacturerCompanyId &&
                manufacturerData.Data.Length >= 1)
            {
                var payload = new byte[manufacturerData.Data.Length];
                Windows.Storage.Streams.DataReader.FromBuffer(manufacturerData.Data).ReadBytes(payload);
                state = AdvertisedState.Parse(payload);
                break;
            }
        }

        var id = Identify(platformId, state);

        // Already surfaced: merge against the shared cache and update.
        if (TryGetCached(id, out var cached) && cached is Advertisement existing)
        {
            // A recognized device has the same id at a new address. The entry
            // moves to that address and takes the name seen there.
            var moved = existing.PlatformId != platformId;
            _pending.TryRemove(platformId, out var early);
            if (string.IsNullOrEmpty(name))
            {
                name = moved
                    ? early is { LocalName.Length: > 0 } ? early.LocalName : BlueConnectConstants.AnonymousDeviceName
                    : existing.LocalName;
            }

            Upsert(existing with
            {
                PlatformId = platformId,
                Address = args.BluetoothAddress,
                AddressType = args.BluetoothAddressType,
                LocalName = name,
                IsConnectable = existing.IsConnectable || connectable,
                IsSecured = state?.IsSecured ?? existing.IsSecured,
                IdentityTokens = state?.IdentityTokens ?? existing.IdentityTokens,
                Rssi = MergeRssi(existing.Rssi, dbm),
                Timestamp = now,
            });
            return;
        }

        // The device is not listed yet. Its packets are merged until both the
        // scan response and the advertisement have been seen, in either order.
        // Listing it on the scan response alone would show it with no pairing
        // state and no tokens.
        var merged = _pending.AddOrUpdate(
            platformId,
            _ => new Advertisement(
                id, platformId, name, connectable, state?.IsSecured ?? false, state?.IdentityTokens ?? default,
                new Rssi(dbm, dbm, dbm), now, args.BluetoothAddress, args.BluetoothAddressType,
                hasService, state is not null),
            (_, pending) => pending with
            {
                Id = id,
                SawService = pending.SawService || hasService,
                SawManufacturerData = pending.SawManufacturerData || state is not null,
                LocalName = string.IsNullOrEmpty(name) ? pending.LocalName : name,
                IsConnectable = pending.IsConnectable || connectable,
                IsSecured = state?.IsSecured ?? pending.IsSecured,
                IdentityTokens = state?.IdentityTokens ?? pending.IdentityTokens,
                Rssi = MergeRssi(pending.Rssi, dbm),
                Timestamp = now,
            });

        if (merged.SawService && merged.SawManufacturerData)
        {
            _pending.TryRemove(platformId, out _);
            Upsert(string.IsNullOrEmpty(merged.LocalName) ? merged with { LocalName = BlueConnectConstants.AnonymousDeviceName } : merged);
        }

        PruneStalePending(now);
    }

    private void PruneStalePending(DateTimeOffset now)
    {
        var cutoff = now - TimeSpan.FromSeconds(BlueConnectConstants.ScannerExpirationSeconds);
        foreach (var (id, pending) in _pending)
        {
            if (pending.Timestamp < cutoff)
            {
                _pending.TryRemove(id, out _);
            }
        }
    }

    private static string FormatMac(ulong address)
        => string.Join(":", Enumerable.Range(0, 6).Reverse().Select(i => ((address >> (8 * i)) & 0xFF).ToString("X2")));
}
