// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import '../secure/advertising_identity.dart';
import 'advertisement.dart';
import 'ble_peripheral.dart';

enum ScanEventType { added, updated, expired }

final class ScanEvent {
  const ScanEvent(this.type, this.advertisement);

  final ScanEventType type;
  final Advertisement advertisement;
}

/// A BLE central that scans for BlueConnect devices and creates peripherals for
/// them. `BackendScanner` implements it over the native scanner of the
/// blueconnect_native plugin, whose `AdvertisementRegistry` keeps the cache.
abstract interface class BleScanner {
  /// Every device seen within the last [BlueConnectConstants.scannerExpiration].
  List<Advertisement> get peripherals;

  bool get isScanning;

  /// The token keys of the app's registrations, one per device and tier. A device
  /// whose tokens match one is listed under that key's device id at every
  /// address. Set the list again whenever a registration changes.
  List<IdentityKey> get identityKeys;
  set identityKeys(List<IdentityKey> value);

  /// Starts scanning. Completes once the radio is on and the scan is running.
  Future<void> start();

  /// Scan events, broadcast; a late listener sees only what happens after it subscribes.
  Stream<ScanEvent> get events;

  /// When [id] was last seen, or null once it has expired from the cache.
  DateTime? lastSeen(String id);

  /// The device's latest advertisement, or null when it is not in the cache.
  Advertisement? current(String id);

  /// Waits until the device has advertised at or after [since]. Completes
  /// with false when it has not done so within [timeout].
  Future<bool> seenSince(String id, DateTime since, Duration timeout);

  /// A peripheral for a device still in the cache. Throws [StateError] once
  /// the entry has expired.
  BlePeripheral createPeripheral(Advertisement advertisement);
}
