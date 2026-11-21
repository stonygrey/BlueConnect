// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import '../abstractions/advertisement.dart';
import '../abstractions/ble_scanner.dart';
import '../abstractions/blueconnect_options.dart';
import '../secure/advertising_identity.dart';

/// The scan cache every backend shares: the last advertisement per device, the
/// identity keys, the event stream, the devices with a connect in progress
/// (which do not expire), and the 5 s expiry sweep.
final class AdvertisementRegistry {
  AdvertisementRegistry({required this.minDbm, required this.maxDbm}) {
    _expiry = Timer.periodic(const Duration(seconds: 5), (_) => _expireStaleEntries());
  }

  /// Exclusive bounds; samples outside them are ignored.
  final int minDbm;
  final int maxDbm;
  final _cache = <String, Advertisement>{};
  final _connections = <String>{};

  /// The device id last recognized at each platform id.
  final _resolved = <String, String>{};

  /// The token keys of the application's pairings.
  List<IdentityKey> identityKeys = const [];
  final _events = StreamController<ScanEvent>.broadcast();
  late final Timer _expiry;

  Stream<ScanEvent> get events => _events.stream;

  List<Advertisement> get peripherals => _cache.values.toList();

  /// The device's latest advertisement, or null when it is not in the cache.
  Advertisement? current(String id) => _cache[id];

  DateTime? lastSeen(String id) => _cache[id]?.timestamp;

  /// Waits until the device has advertised at or after [since]. Completes
  /// with false when it has not done so within [timeout].
  Future<bool> seenSince(String id, DateTime since, Duration timeout) async {
    final seen = lastSeen(id);
    if (seen != null && !seen.isBefore(since)) return true;
    try {
      await events.firstWhere((e) => e.type != ScanEventType.expired && e.advertisement.id == id).timeout(timeout);
      return true;
    } on TimeoutException {
      return false;
    } on StateError {
      // The registry was closed, and the stream ended with nothing in it.
      return false;
    }
  }

  /// Works out the [Advertisement.id] for a packet the platform reported under
  /// [platformId]. A backend calls this first and keys everything else by the
  /// result.
  ///
  /// A packet whose tokens match one of [identityKeys] gets that key's device
  /// id, which is remembered for the platform id. A packet without tokens gets
  /// the id remembered for its platform id.
  ///
  /// Pairing and unpairing change the keys, so the answer can change. The entry
  /// under the old answer is then removed, so the device is not listed twice.
  String identify(String platformId, AdvertisedState? state) {
    final known = _resolved[platformId];
    if (state == null) return known ?? platformId;
    String? id;
    for (final key in identityKeys) {
      if (key.matches(state.identityTokens)) {
        id = key.deviceId;
        break;
      }
    }
    if (id == known) return id ?? platformId;
    if (id == null) {
      _resolved.remove(platformId);
    } else {
      _resolved[platformId] = id;
    }
    // The entry under the old answer belongs to this platform id only if the
    // device was last seen there. A recognized device that has since been
    // seen at another address keeps its entry.
    final stale = known ?? platformId;
    if (_cache[stale]?.platformId == platformId) {
      _events.add(ScanEvent(ScanEventType.expired, _cache.remove(stale)!));
    }
    return id ?? platformId;
  }

  /// Merges one packet into the entry for [id], which [identify] returned for
  /// it. [state] is null for a packet without the Stony Grey manufacturer
  /// data, and the entry then keeps its status and tokens.
  void observe({
    required String id,
    required String platformId,
    required String localName,
    required bool isConnectable,
    required AdvertisedState? state,
    required int dbm,
  }) {
    final previous = _cache[id];
    final advertisement = Advertisement(
      id: id,
      platformId: platformId,
      localName: localName,
      isConnectable: isConnectable,
      isSecured: state?.isSecured ?? previous?.isSecured ?? false,
      identityTokens: state?.identityTokens ?? previous?.identityTokens ?? Uint8List(0),
      rssi: previous == null ? Rssi.single(dbm) : _mergeRssi(previous.rssi, dbm),
      timestamp: DateTime.now(),
    );
    _cache[id] = advertisement;
    _events.add(ScanEvent(previous == null ? ScanEventType.added : ScanEventType.updated, advertisement));
  }

  /// Marks a device as connecting or connected so that it is not expired
  /// while it has stopped advertising.
  void register(String id) => _connections.add(id);

  void unregister(String id) => _connections.remove(id);

  void close() {
    _expiry.cancel();
    _events.close();
  }

  Rssi _mergeRssi(Rssi previous, int dbm) => dbm > minDbm && dbm < maxDbm
      ? Rssi(dbm, previous.minDbm < dbm ? previous.minDbm : dbm, previous.maxDbm > dbm ? previous.maxDbm : dbm)
      : previous;

  void _expireStaleEntries() {
    final cutoff = DateTime.now().subtract(BlueConnectConstants.scannerExpiration);
    final expired = _cache.values.where((a) => a.timestamp.isBefore(cutoff) && !_connections.contains(a.id)).toList();
    for (final advertisement in expired) {
      _cache.remove(advertisement.id);
      _events.add(ScanEvent(ScanEventType.expired, advertisement));
    }
    // A platform id is remembered only while its device was last seen there.
    // A recognized device leaves one behind at every address change.
    _resolved.removeWhere((platformId, id) => _cache[id]?.platformId != platformId);
  }
}
