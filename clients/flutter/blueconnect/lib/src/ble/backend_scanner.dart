// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:blueconnect_native/blueconnect_native.dart';
import 'package:flutter/services.dart';

import '../abstractions/advertisement.dart';
import '../abstractions/ble_peripheral.dart';
import '../abstractions/ble_scanner.dart';
import '../abstractions/blueconnect_options.dart';
import '../abstractions/exceptions.dart';
import '../secure/advertising_identity.dart';
import 'backend_peripheral.dart';

/// The scanner of the blueconnect_native plugin: AndroidScanner on Android
/// and CoreBluetoothScanner on iOS and macOS, the backends of the Kotlin and
/// Swift clients. The native scanner's AdvertisementRegistry recognizes
/// registered devices, keeps the scan cache, and builds each advertisement. The
/// plugin sends every scan event with the whole advertisement, and this class
/// keeps a copy of the cache from those events for the synchronous calls of
/// [BleScanner].
///
/// The class is also the plugin's [BlueConnectFlutterApi]. It routes each
/// connection state and received value to the [BackendPeripheral] with the
/// handle the plugin names.
final class BackendScanner implements BleScanner, BlueConnectFlutterApi {
  /// Registers the scanner to receive the plugin's calls. [host] is the
  /// plugin's interface; a test passes a fake of it.
  BackendScanner({this.options = const BlueConnectOptions(), BlueConnectHostApi? host})
    : _host = host ?? BlueConnectHostApi() {
    BlueConnectFlutterApi.setUp(this);
  }

  final BlueConnectOptions options;
  final BlueConnectHostApi _host;
  final _cache = <String, Advertisement>{};
  final _events = StreamController<ScanEvent>.broadcast();
  final _peripherals = <int, BackendPeripheral>{};
  List<IdentityKey> _identityKeys = const [];
  Future<void>? _starting;
  bool _scanning = false;
  bool _throughputControl = false;
  int _nextHandle = 1;

  @override
  List<Advertisement> get peripherals => _cache.values.toList();

  @override
  bool get isScanning => _scanning;

  @override
  Stream<ScanEvent> get events => _events.stream;

  @override
  List<IdentityKey> get identityKeys => _identityKeys;

  /// Keeps [value] for the getter and sends it to the native scanner, which
  /// matches the tokens of each packet against it.
  @override
  set identityKeys(List<IdentityKey> value) {
    _identityKeys = List.unmodifiable(value);
    unawaited(
      _host.setIdentityKeys([
        for (final key in value) IdentityKeyMessage(deviceId: key.deviceId, slot: key.slot, key: key.key),
      ]),
    );
  }

  @override
  DateTime? lastSeen(String id) => _cache[id]?.timestamp;

  @override
  Advertisement? current(String id) => _cache[id];

  @override
  Future<bool> seenSince(String id, DateTime since, Duration timeout) async {
    final seen = lastSeen(id);
    if (seen != null && !seen.isBefore(since)) return true;
    return _host.seenSince(id, since.millisecondsSinceEpoch, timeout.inMilliseconds);
  }

  /// Starts the native scan. On Android the plugin first requests the
  /// Bluetooth permissions that have not been granted.
  @override
  Future<void> start() => _starting ??= _start().whenComplete(() => _starting = null);

  Future<void> _start() async {
    if (_scanning) return;
    final info = await guarded(
      () => _host.start(
        OptionsMessage(
          serviceUuid: options.serviceUuid,
          rxCharacteristicUuid: options.rxCharacteristicUuid,
          txCharacteristicUuid: options.txCharacteristicUuid,
          manufacturerCompanyId: options.manufacturerCompanyId,
          connectTimeoutMillis: options.connectTimeout.inMilliseconds,
          connectRetryTimeoutMillis: options.connectRetryTimeout.inMilliseconds,
          retryOnlyWhileAdvertising: options.retryOnlyWhileAdvertising,
        ),
      ),
    );
    _throughputControl = info.throughputControl;
    _scanning = true;
  }

  /// A peripheral for a device in the cache. The peripheral implements
  /// [ThroughputControl] where the native peripheral does, which the plugin
  /// reported when the scan started.
  @override
  BlePeripheral createPeripheral(Advertisement advertisement) {
    final cached = _cache[advertisement.id];
    if (cached == null) {
      throw StateError("'${advertisement.localName}' (${advertisement.id}) is no longer in the scan cache.");
    }
    final handle = _nextHandle++;
    // A failure is reported by the peripheral's next call, which awaits it.
    final created = guarded(() => _host.createPeripheral(handle, cached.id))..ignore();
    final peripheral = _throughputControl
        ? ThroughputBackendPeripheral(this, _host, handle, cached, created)
        : BackendPeripheral(this, _host, handle, cached, created);
    _peripherals[handle] = peripheral;
    return peripheral;
  }

  /// Called by [BackendPeripheral.close] once the plugin has released the
  /// handle.
  void release(int handle) => _peripherals.remove(handle);

  @override
  void scanEvent(ScanEventTypeMessage type, AdvertisementMessage advertisement) {
    final value = advertisementFrom(advertisement);
    switch (type) {
      case ScanEventTypeMessage.added:
      case ScanEventTypeMessage.updated:
        _cache[value.id] = value;
      case ScanEventTypeMessage.expired:
        _cache.remove(value.id);
    }
    _events.add(ScanEvent(ScanEventType.values[type.index], value));
  }

  @override
  void connectionStateChanged(int handle, ConnectionStateMessage state) =>
      _peripherals[handle]?.stateChanged(ConnectionState.values[state.index]);

  @override
  void received(int handle, Uint8List value) => _peripherals[handle]?.receive(value);

  /// The [Advertisement] the plugin sent.
  static Advertisement advertisementFrom(AdvertisementMessage m) {
    DateTime time(int millis) => DateTime.fromMillisecondsSinceEpoch(millis);
    final interval = m.intervalMillis;
    return Advertisement(
      id: m.id,
      platformId: m.platformId,
      localName: m.localName,
      isConnectable: m.isConnectable,
      isSecured: m.isSecured,
      model: m.model,
      identityTokens: m.identityTokens,
      rssi: Rssi(m.rssiDbm, m.rssiMinDbm, m.rssiMaxDbm),
      timestamp: time(m.timestampMillis),
      status: m.status,
      formatVersion: m.formatVersion,
      packetCount: m.packetCount,
      firstSeen: time(m.firstSeenMillis),
      addressSince: time(m.addressSinceMillis),
      addressesSeen: m.addressesSeen,
      interval: interval == null ? null : Duration(milliseconds: interval),
      lowTokenMatches: m.lowTokenMatches,
      highTokenMatches: m.highTokenMatches,
      details: switch (m.details) {
        null => null,
        final d => PacketDetails(
          advertisingData: d.advertisingData,
          scanResponse: d.scanResponse,
          joinedRecord: d.joinedRecord,
          parsedFields: switch (d.parsedFields) {
            null => null,
            final f => ParsedAdvertisementFields(
              manufacturerData: f.manufacturerData,
              serviceUuids: f.serviceUuids,
              localName: f.localName,
              txPowerLevel: f.txPowerLevel,
            ),
          },
          isLegacy: d.isLegacy,
          primaryPhy: d.primaryPhy,
          secondaryPhy: d.secondaryPhy,
          txPower: d.txPower,
          reportsTxPower: d.reportsTxPower,
          addressType: switch (d.addressType) {
            null => null,
            AddressTypeMessage.publicAddress => AddressType.public,
            AddressTypeMessage.randomAddress => AddressType.random,
          },
          pduType: d.pduType,
        ),
      },
    );
  }

  /// Runs [call] and turns the plugin's error into the exception the native
  /// library threw: `timeout` into [BleTimeoutException], `link-security`
  /// into [LinkSecurityException], `invalid-operation` into [StateError], and
  /// any other code into [BleTransportException].
  static Future<T> guarded<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (e) {
      final message = e.message ?? e.code;
      throw switch (e.code) {
        'timeout' => BleTimeoutException(message, e),
        'link-security' => LinkSecurityException(message, e),
        'invalid-operation' => StateError(message),
        _ => BleTransportException(message, e),
      };
    }
  }
}
