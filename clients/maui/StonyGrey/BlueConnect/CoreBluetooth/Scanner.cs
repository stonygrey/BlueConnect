// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Collections.Concurrent;

using global::CoreBluetooth;
using CoreFoundation;
using Foundation;

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Core;

namespace StonyGrey.BlueConnect.CoreBluetooth;

/// <summary>
/// CoreBluetooth-backed scanner. Scans continuously for peripherals advertising
/// <see cref="BlueConnectOptions.ServiceUuid"/>; CoreBluetooth aggregates
/// advertisement and scan response data, so discoveries arrive here already merged.
///
/// CoreBluetooth reports neither the device's address nor the advertised
/// bytes, the PHY, or the PDU type. It reports the fields it has parsed, and
/// the scanner passes those on as <see cref="AdvertisedFields"/>.
/// </summary>
public class Scanner : ScannerBase
{
    private readonly CBUUID _serviceUuid;

    private readonly DispatchQueue _queue = new("com.stonygrey.blueconnect.ble");
    private readonly CBCentralManager _central;
    private readonly CentralDelegate _centralDelegate;
    private readonly ConcurrentDictionary<string, CBPeripheral> _nativePeripherals = new();
    private TaskCompletionSource? _startTcs;
    private volatile bool _startRequested;

    public Scanner(IOptions<BlueConnectOptions> options, ILogger<Scanner> logger)
        : base(options, logger)
    {
        _serviceUuid = CBUUID.FromString(Options.ServiceUuid.ToString());
        _centralDelegate = new CentralDelegate(this);
        _central = new CBCentralManager(_centralDelegate, _queue);
    }

    public override (int MinDbm, int MaxDbm) RssiLimits => (-127, 0);

    public override bool IsScanning => _central.IsScanning;

    /// <summary>
    /// Begins scanning. The returned task completes once scanning is actually
    /// running, which may wait on the central powering on.
    /// </summary>
    public override Task Start(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(IsDisposed, this);

        if (_central.IsScanning)
        {
            return Task.CompletedTask;
        }

        _startRequested = true;
        var tcs = _startTcs;
        if (tcs is null)
        {
            var fresh = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            tcs = Interlocked.CompareExchange(ref _startTcs, fresh, null) ?? fresh;
        }

        TryStartScan();
        return tcs.Task.WaitAsync(cancellationToken);
    }

    public override IPeripheral CreatePeripheral(IAdvertisement advertisement)
        => TryGetCached(advertisement.Id, out var cached) && _nativePeripherals.TryGetValue(advertisement.Id, out var native)
            ? new Peripheral(this, _central, native, cached, Options)
            : throw new InvalidOperationException($"'{advertisement.LocalName}' ({advertisement.Id}) is no longer in the scan cache.");

    protected override void OnExpired(IAdvertisement advertisement)
        => _nativePeripherals.TryRemove(advertisement.Id, out _);

    /// <summary>
    /// The native peripheral the device was last discovered as. A recognized
    /// device is a new <see cref="CBPeripheral"/> after each address change,
    /// so a connect asks for it each time.
    /// </summary>
    internal CBPeripheral? Native(string id)
        => _nativePeripherals.TryGetValue(id, out var native) ? native : null;

    protected override void ReleaseCore()
    {
        _startRequested = false;
        Interlocked.Exchange(ref _startTcs, null)?.TrySetCanceled();
        if (_central.IsScanning)
        {
            _central.StopScan();
        }

        _centralDelegate.Dispose();
        _central.Dispose();
        _queue.Dispose();
    }

    private void OnStateUpdated() => TryStartScan();

    private void TryStartScan()
    {
        if (!_startRequested)
        {
            return;
        }

        switch (_central.State)
        {
            case CBManagerState.PoweredOn:
                if (!_central.IsScanning)
                {
                    _central.ScanForPeripherals(
                        new[] { _serviceUuid },
                        new PeripheralScanningOptions { AllowDuplicatesKey = true });
                }

                _startTcs?.TrySetResult();
                break;

            case CBManagerState.Unsupported or CBManagerState.Unauthorized:
                _startTcs?.TrySetException(
                    new BleTransportException($"Bluetooth is unavailable: {_central.State}."));
                break;

            // Unknown / Resetting / PoweredOff: keep waiting for the next state update.
        }
    }

    private void OnDiscovered(CBPeripheral peripheral, NSDictionary advertisementData, NSNumber rssi)
    {
        var platformId = peripheral.Identifier.AsString();
        var localName = advertisementData[CBAdvertisement.DataLocalNameKey] as NSString;
        // The name comes from the advertisement only. peripheral.Name is
        // CoreBluetooth's cached copy of the GAP name, and it would go on
        // showing a name after the device had left registration mode.
        var name = BlueConnectConstants.DisplayName(localName?.ToString());
        var isConnectable = (advertisementData[CBAdvertisement.IsConnectable] as NSNumber)?.BoolValue ?? false;
        var dbm = rssi.Int32Value;
        var now = DateTimeOffset.Now;

        // The manufacturer data holds the company id, the status byte, and
        // the identity tokens. A packet without it leaves the last values
        // in place.
        AdvertisedState? state = null;
        if (advertisementData[CBAdvertisement.DataManufacturerDataKey] is NSData manufacturerData &&
            manufacturerData.Length >= 3)
        {
            var bytes = manufacturerData.ToArray();
            if (bytes[0] == (Options.ManufacturerCompanyId & 0xFF) &&
                bytes[1] == (Options.ManufacturerCompanyId >> 8))
            {
                state = AdvertisedState.Parse(bytes.AsSpan(2));
            }
        }

        var id = Identify(platformId, state);
        var track = Observe(id, platformId, state, new PacketDetails { Fields = Fields(advertisementData, localName) });
        _nativePeripherals[id] = peripheral;

        var advertisement = TryGetCached(id, out var previous)
            ? new Advertisement(
                id, platformId, name, isConnectable, state?.IsSecured ?? previous.IsSecured,
                state?.IdentityTokens ?? previous.IdentityTokens, MergeRssi(previous.Rssi, dbm), now)
            { Model = state?.Model ?? previous.Model, Track = track }
            : new Advertisement(
                id, platformId, name, isConnectable, state?.IsSecured ?? false, state?.IdentityTokens ?? default,
                new Rssi(dbm, dbm, dbm), now)
            { Model = state?.Model ?? 0, Track = track };

        Upsert(advertisement);
    }

    /// <summary>
    /// The fields of the advertisement dictionary that the app shows: the
    /// local name, the manufacturer data, the service UUIDs, and the TX power
    /// level. A key the dictionary does not have is left null.
    /// </summary>
    private static AdvertisedFields Fields(NSDictionary advertisementData, NSString? localName)
    {
        var manufacturerData = advertisementData[CBAdvertisement.DataManufacturerDataKey] is NSData data
            ? (ReadOnlyMemory<byte>?)data.ToArray()
            : null;
        var serviceUuids = advertisementData[CBAdvertisement.DataServiceUUIDsKey] is NSArray uuids
            ? (NSArray.FromArray<CBUUID>(uuids) ?? []).Select(uuid => uuid.ToString().ToUpperInvariant()).ToArray()
            : null;
        var txPowerLevel = (advertisementData[CBAdvertisement.DataTxPowerLevelKey] as NSNumber)?.Int32Value;
        return new AdvertisedFields(localName?.ToString(), manufacturerData, serviceUuids, txPowerLevel);
    }

    // The central reports a peripheral by the platform's identifier, and a
    // connection is registered under the device's id. Identify maps one to
    // the other.
    internal void OnConnected(CBPeripheral peripheral)
    {
        if (TryGetConnection(Identify(peripheral.Identifier.AsString(), null), out var p) && p is Peripheral target)
        {
            target.OnConnected();
        }
    }

    internal void OnConnectFailed(CBPeripheral peripheral, NSError? error)
    {
        if (TryGetConnection(Identify(peripheral.Identifier.AsString(), null), out var p) && p is Peripheral target)
        {
            target.OnConnectFailed(error);
        }
    }

    internal void OnDisconnected(CBPeripheral peripheral, NSError? error)
    {
        if (TryGetConnection(Identify(peripheral.Identifier.AsString(), null), out var p) && p is Peripheral target)
        {
            target.OnDisconnected(error);
        }
    }

    private sealed class CentralDelegate(Scanner scanner) : CBCentralManagerDelegate
    {
        public override void UpdatedState(CBCentralManager central) => scanner.OnStateUpdated();

        public override void DiscoveredPeripheral(CBCentralManager central, CBPeripheral peripheral, NSDictionary advertisementData, NSNumber RSSI)
            => scanner.OnDiscovered(peripheral, advertisementData, RSSI);

        public override void ConnectedPeripheral(CBCentralManager central, CBPeripheral peripheral)
            => scanner.OnConnected(peripheral);

        public override void FailedToConnectPeripheral(CBCentralManager central, CBPeripheral peripheral, NSError? error)
            => scanner.OnConnectFailed(peripheral, error);

        public override void DisconnectedPeripheral(CBCentralManager central, CBPeripheral peripheral, NSError? error)
            => scanner.OnDisconnected(peripheral, error);
    }
}
