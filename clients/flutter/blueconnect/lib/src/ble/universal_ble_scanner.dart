// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:universal_ble/universal_ble.dart';

import '../abstractions/advertisement.dart';
import '../abstractions/ble_peripheral.dart';
import '../abstractions/ble_scanner.dart';
import '../abstractions/blueconnect_options.dart';
import '../abstractions/exceptions.dart';
import '../core/advertisement_registry.dart';
import '../secure/advertising_identity.dart';
import 'universal_ble_peripheral.dart';

/// The scanner over the universal_ble plugin, filtered on the Verdigris service
/// UUID. universal_ble strips the company id from manufacturer data, so the
/// first payload byte is the status byte. The plugin does not expose the
/// connectable flag, so every device is reported as connectable.
final class BackendScanner implements BleScanner {
  BackendScanner({this.options = const BlueConnectOptions()});

  final BlueConnectOptions options;
  final _registry = AdvertisementRegistry(minDbm: -127, maxDbm: 20);
  StreamSubscription<BleDevice>? _results;
  bool _scanning = false;

  @override
  List<Advertisement> get peripherals => _registry.peripherals;

  @override
  bool get isScanning => _scanning;

  @override
  Stream<ScanEvent> get events => _registry.events;

  @override
  List<IdentityKey> get identityKeys => _registry.identityKeys;

  @override
  set identityKeys(List<IdentityKey> value) => _registry.identityKeys = value;

  @override
  DateTime? lastSeen(String id) => _registry.lastSeen(id);

  @override
  Advertisement? current(String id) => _registry.current(id);

  @override
  Future<bool> seenSince(String id, DateTime since, Duration timeout) => _registry.seenSince(id, since, timeout);

  @override
  Future<void> start() async {
    if (_scanning) return;
    // Android 12 and later need BLUETOOTH_SCAN and BLUETOOTH_CONNECT at
    // runtime. Scanning is not used to derive location, so no location permission.
    if (!await UniversalBle.hasPermissions(withAndroidFineLocation: false)) {
      await UniversalBle.requestPermissions(withAndroidFineLocation: false);
    }
    final state = await UniversalBle.getBluetoothAvailabilityState();
    if (state == AvailabilityState.unsupported || state == AvailabilityState.unauthorized) {
      throw BleTransportException('Bluetooth is unavailable: ${state.name}.');
    }
    if (state == AvailabilityState.poweredOff) {
      throw BleTransportException('Bluetooth is disabled.');
    }
    _results ??= UniversalBle.scanStream.listen(_handle);
    await UniversalBle.startScan(scanFilter: ScanFilter(withServices: [options.serviceUuid]));
    _scanning = true;
  }

  @override
  BlePeripheral createPeripheral(Advertisement advertisement) {
    final cached = _registry.current(advertisement.id);
    if (cached == null) {
      throw StateError("'${advertisement.localName}' (${advertisement.id}) is no longer in the scan cache.");
    }
    return BackendPeripheral(this, cached, options);
  }

  /// Marks a device as connecting so that the registry does not expire it.
  void register(String id) => _registry.register(id);

  void unregister(String id) => _registry.unregister(id);

  void _handle(BleDevice device) {
    // The name comes from this packet only. A paired device stops advertising
    // its serial number when it leaves pairing mode, and the row must then
    // stop showing it.
    final name = BlueConnectConstants.displayName(device.name);
    // A packet without the manufacturer data leaves the last status and
    // tokens in place.
    AdvertisedState? state;
    for (final data in device.manufacturerDataList) {
      if (data.companyId == options.manufacturerCompanyId) {
        state = AdvertisedState.parse(data.payload) ?? state;
      }
    }
    final id = _registry.identify(device.deviceId, state);
    _registry.observe(
      id: id,
      platformId: device.deviceId,
      localName: name,
      isConnectable: true,
      state: state,
      dbm: device.rssi ?? 0,
    );
  }
}
