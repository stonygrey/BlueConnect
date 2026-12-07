// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Linq;

using Android.Bluetooth;
using Android.Bluetooth.LE;
using Android.Content;
using Android.OS;

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Core;

namespace StonyGrey.BlueConnect.Droid;

/// <summary>
/// Android scanner over <see cref="BluetoothLeScanner"/>, filtered on <see
/// cref="BlueConnectOptions.ServiceUuid"/>. Android merges the advertisement
/// and the scan response into one <c>ScanResult</c>, so the filter matches
/// although the firmware puts the UUID in the scan response.
///
/// <c>ScanRecord.GetBytes</c> returns the advertising data, then the scan
/// response, then zero padding, without marking where the scan response
/// starts. The scanner splits a legacy record with
/// <see cref="AdStructures.SplitJoinedRecord"/>, and passes a record it cannot
/// split as one.
///
/// Android lowers the duty cycle of a scan that has run for 5 minutes, and
/// the scan then reports about a tenth of the advertisements. The scanner
/// therefore stops the scan and starts it again every <see
/// cref="RestartInterval"/>. The scan cache is kept across a restart.
///
/// Needs BLUETOOTH_SCAN at runtime, and BLUETOOTH_CONNECT to connect.
/// </summary>
public class Scanner : ScannerBase
{
    /// <summary>Shorter than the 5 minutes after which Android lowers a scan's duty cycle.</summary>
    private static readonly TimeSpan RestartInterval = TimeSpan.FromMinutes(4);

    private readonly ScannerCallback _callback;
    private BluetoothLeScanner? _scanner;
    private IDisposable? _restarts;
    private volatile bool _isScanning;

    public Scanner(IOptions<BlueConnectOptions> options, ILogger<Scanner> logger)
        : base(options, logger)
        => _callback = new ScannerCallback(this);

    public override (int MinDbm, int MaxDbm) RssiLimits => (-127, 20);

    public override bool IsScanning => _isScanning;

    public override Task Start(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(IsDisposed, this);

        if (_isScanning)
        {
            return Task.CompletedTask;
        }

        var manager = Android.App.Application.Context.GetSystemService(Context.BluetoothService) as BluetoothManager;
        var adapter = manager?.Adapter;
        if (adapter is null || !adapter.IsEnabled)
        {
            return Task.FromException(new BleTransportException("Bluetooth is unavailable or turned off."));
        }

        _scanner = adapter.BluetoothLeScanner
            ?? throw new BleTransportException("BluetoothLeScanner is unavailable.");

        try
        {
            StartScan(_scanner);
        }
        catch (Java.Lang.SecurityException ex)
        {
            return Task.FromException(new BleTransportException(
                "Bluetooth scan permission has not been granted (BLUETOOTH_SCAN).", ex));
        }

        _isScanning = true;
        _restarts?.Dispose();
        _restarts = Observable.Interval(RestartInterval).Subscribe(_ => Restart());
        return Task.CompletedTask;
    }

    private void StartScan(BluetoothLeScanner scanner)
    {
        using var filterBuilder = new ScanFilter.Builder();
        using var parcelUuid = ParcelUuid.FromString(Options.ServiceUuid.ToString());
        var filter = filterBuilder.SetServiceUuid(parcelUuid).Build()
            ?? throw new InvalidOperationException("Failed to build scan filter.");

        using var settingsBuilder = new ScanSettings.Builder();
        var settings = settingsBuilder.SetScanMode(Android.Bluetooth.LE.ScanMode.LowLatency).Build()
            ?? throw new InvalidOperationException("Failed to build scan settings.");

        scanner.StartScan(new[] { filter }, settings, _callback);
    }

    /// <summary>
    /// Stops the scan and starts it again. When the scan is not running
    /// afterwards, the restarts end until <see cref="Start"/> is called
    /// again. A failed start is not tried again here, because Android
    /// refuses an app that starts more than 5 scans in 30 s.
    /// </summary>
    private void Restart()
    {
        if (_isScanning && _scanner is { } scanner)
        {
            try
            {
                scanner.StopScan(_callback);
                StartScan(scanner);
                return;
            }
            catch (Exception ex)
            {
                // The adapter may be off, or the permission withdrawn.
                Logger.Here().LogWarning(ex, "The BLE scan could not be restarted.");
                _isScanning = false;
            }
        }

        _restarts?.Dispose();
    }

    public override IPeripheral CreatePeripheral(IAdvertisement advertisement)
        => TryGetCached(advertisement.Id, out var cached)
            ? new Peripheral(this, cached, Options)
            : throw new InvalidOperationException($"'{advertisement.LocalName}' ({advertisement.Id}) is no longer in the scan cache.");

    protected override void ReleaseCore()
    {
        _restarts?.Dispose();
        var scanner = Interlocked.Exchange(ref _scanner, null);
        if (_isScanning && scanner is not null)
        {
            try
            {
                scanner.StopScan(_callback);
            }
            catch (Exception ex)
            {
                // The adapter may already be off.
                Logger.Here().LogDebug(ex, "Stopping the BLE scan during disposal failed.");
            }
        }

        _isScanning = false;
        _callback.Dispose();
        scanner?.Dispose();
    }

    private void OnScanResult(ScanResult result)
    {
        // Copy everything out of the Java objects, then dispose the wrappers:
        // nothing Java-owned survives past this method.
        string? platformId;
        string? name;
        bool connectable;
        int dbm;
        AdvertisedState? state = null;
        PacketDetails details;

        var device = result.Device;
        var record = result.ScanRecord;
        try
        {
            platformId = device?.Address;
            name = record?.DeviceName;
            connectable = !OperatingSystem.IsAndroidVersionAtLeast(26) || result.IsConnectable;
            dbm = result.Rssi;

            // Android strips the company id: the returned bytes start at the status byte.
            var manufacturerData = record?.GetManufacturerSpecificData(Options.ManufacturerCompanyId);
            if (manufacturerData is not null)
            {
                state = AdvertisedState.Parse(manufacturerData);
            }

            details = Details(result, device, record?.GetBytes());
        }
        finally
        {
            record?.Dispose();
            device?.Dispose();
            result.Dispose();
        }

        if (platformId is null)
        {
            return;
        }

        var id = Identify(platformId, state);
        var track = Observe(id, platformId, state, details);
        var now = DateTimeOffset.Now;
        name = string.IsNullOrEmpty(name) ? null : BlueConnectConstants.DisplayName(name);
        var displayName = name ?? BlueConnectConstants.AnonymousDeviceName;

        // A recognized device keeps its entry when it changes address. The
        // name is taken from the new address then, because the device shows
        // its name only in registration mode.
        var advertisement = TryGetCached(id, out var previous)
            ? new Advertisement(
                id,
                platformId,
                name ?? (previous.PlatformId == platformId ? previous.LocalName : displayName),
                connectable,
                state?.IsSecured ?? previous.IsSecured,
                state?.IdentityTokens ?? previous.IdentityTokens,
                MergeRssi(previous.Rssi, dbm),
                now)
            { Model = state?.Model ?? previous.Model, Track = track }
            : new Advertisement(
                id, platformId, displayName, connectable, state?.IsSecured ?? false, state?.IdentityTokens ?? default,
                new Rssi(dbm, dbm, dbm), now)
            { Model = state?.Model ?? 0, Track = track };

        Upsert(advertisement);
    }

    /// <summary>
    /// Copies what Android reports about the packet beyond the fields of the
    /// advertisement. <c>ScanResult.TxPower</c> is
    /// <see cref="PacketDetails.TxPowerNotPresent"/> when the controller
    /// reported none, and is passed on as it is.
    /// <c>BluetoothDevice.AddressType</c> needs API 35.
    /// </summary>
    private static PacketDetails Details(ScanResult result, BluetoothDevice? device, byte[]? bytes)
    {
        var legacy = result.IsLegacy;
        var split = default(SplitRecord);
        ReadOnlyMemory<byte>? joined = null;
        if (bytes is not null)
        {
            split = legacy ? AdStructures.SplitJoinedRecord(bytes) : null;
            if (split is null)
            {
                joined = bytes.AsMemory(0, AdStructures.Parse(bytes).SignificantLength);
            }
        }

        BleAddressType? addressType = null;
        if (OperatingSystem.IsAndroidVersionAtLeast(35) && device is not null)
        {
            addressType = device.AddressType switch
            {
                AddressType.Public => BleAddressType.Public,
                AddressType.Random => BleAddressType.Random,
                _ => null,
            };
        }

        return new PacketDetails
        {
            AdvertisingData = split?.AdvertisingData,
            ScanResponse = split?.ScanResponse,
            JoinedRecord = joined,
            IsLegacy = legacy,
            PrimaryPhy = (int)result.PrimaryPhy,
            SecondaryPhy = (int)result.SecondaryPhy,
            TxPower = (int)result.TxPower,
            AddressType = addressType,
            PlatformIdIsAddress = true,
        };
    }

    private void OnScanFailed(ScanFailure errorCode)
    {
        Logger.Here().LogWarning("BLE scan failed: {Error}.", errorCode);
        _isScanning = errorCode == ScanFailure.AlreadyStarted && _isScanning;
    }

    private sealed class ScannerCallback(Scanner scanner) : ScanCallback
    {
        public override void OnScanResult(ScanCallbackType callbackType, ScanResult? result)
        {
            if (result is not null)
            {
                scanner.OnScanResult(result);
            }
        }

        public override void OnBatchScanResults(IList<ScanResult>? results)
        {
            if (results is null)
            {
                return;
            }

            foreach (var result in results)
            {
                scanner.OnScanResult(result);
            }
        }

        public override void OnScanFailed(ScanFailure errorCode) => scanner.OnScanFailed(errorCode);
    }
}
