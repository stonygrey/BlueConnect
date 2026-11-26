// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import '../abstractions/advertisement.dart';
import '../abstractions/ble_peripheral.dart';
import '../abstractions/blueconnect_options.dart';
import '../abstractions/exceptions.dart';
import '../core/connect_retry.dart';
import '../core/receive_queue.dart';
import 'universal_ble_scanner.dart';

/// One GATT connection through universal_ble. The plugin queues GATT
/// operations itself and returns futures, so this class only orders them:
/// connect, request the MTU, discover, subscribe, then one write at a time.
final class BackendPeripheral implements BlePeripheral, ThroughputControl {
  BackendPeripheral(this._scanner, this._initial, this._options);

  /// How recent the last advertisement must be for a connect to start at once,
  /// and how long a connect waits to hear the device otherwise. Both values
  /// were found by trial.
  static const _heardWithin = Duration(seconds: 2);
  static const _waitToBeHeard = Duration(seconds: 3);

  /// The advertisement this peripheral was created from.
  final Advertisement _initial;

  /// The platform id of the current or the last connect attempt.
  late String _target = _initial.platformId;

  final BackendScanner _scanner;
  final BlueConnectOptions _options;
  final _received = ReceiveQueue();
  final _states = StreamController<ConnectionState>.broadcast();
  StreamSubscription<Uint8List>? _values;
  StreamSubscription<bool>? _connection;
  bool _connected = false;
  bool _closed = false;
  int _mtu = 0;

  /// The device's latest advertisement. Once the scanner has dropped the
  /// device, it is the advertisement this peripheral was created from.
  @override
  Advertisement get advertisement => _scanner.current(_initial.id) ?? _initial;

  @override
  bool get isConnected => _connected;

  @override
  int get mtu => _connected ? _mtu : 0;

  @override
  Stream<ConnectionState> get states => _states.stream;

  @override
  Future<void> connect() async {
    if (_closed) {
      throw StateError('The peripheral has been closed.');
    }
    await ConnectRetry.run(
      options: _options,
      name: advertisement.localName,
      isPresent: () {
        final seen = _scanner.lastSeen(_initial.id);
        return seen != null && DateTime.now().difference(seen) <= BlueConnectConstants.scannerExpiration;
      },
      attempt: _connectOnce,
    );
  }

  Future<void> _connectOnce(Duration timeout) async {
    // The device changes address from time to time and does not advertise while
    // connected, so an old advertisement may hold an address it has left. The
    // attempt waits a moment to hear the device again, then goes ahead with the
    // address it has.
    if (_scanner.isScanning) {
      await _scanner.seenSince(_initial.id, DateTime.now().subtract(_heardWithin), _waitToBeHeard);
    }
    // A recognized device keeps its id when it changes address, so the
    // platform id is read for each attempt. The listeners of the address it
    // has left are cancelled.
    final target = advertisement.platformId;
    if (target != _target) {
      await _values?.cancel();
      await _connection?.cancel();
      _values = null;
      _connection = null;
      _target = target;
    }
    _scanner.register(_initial.id);
    try {
      await _connectCore().timeout(timeout);
      _connected = true;
      _states.add(ConnectionState.connected);
    } on TimeoutException {
      await _abortConnect();
      throw BleTimeoutException("Connecting to '${advertisement.localName}' timed out after ${timeout.inSeconds}s.");
    } catch (_) {
      await _abortConnect();
      rethrow;
    }
  }

  Future<void> _connectCore() async {
    final id = _target;
    _connection ??= UniversalBle.connectionStream(id).listen((connected) {
      if (!connected && _connected) {
        _connected = false;
        _states.add(ConnectionState.disconnected);
        _received.close(BleTransportException('Peripheral disconnected.'));
      }
    });
    await UniversalBle.connect(id);
    // The plugin reports the negotiated ATT MTU; the usable payload is 3 less.
    int att;
    try {
      att = await UniversalBle.requestMtu(id, 247);
    } catch (_) {
      att = 23;
    }
    _mtu = att - 3 < 20 ? 20 : att - 3;
    final services = await UniversalBle.discoverServices(id);
    final service = services.where((s) => _sameUuid(s.uuid, _options.serviceUuid)).firstOrNull;
    if (service == null) {
      throw BleTransportException('Peripheral does not expose GATT service ${_options.serviceUuid}.');
    }
    if (!service.characteristics.any((c) => _sameUuid(c.uuid, _options.rxCharacteristicUuid))) {
      throw BleTransportException('RX characteristic ${_options.rxCharacteristicUuid} not found.');
    }
    if (!service.characteristics.any((c) => _sameUuid(c.uuid, _options.txCharacteristicUuid))) {
      throw BleTransportException('TX characteristic ${_options.txCharacteristicUuid} not found.');
    }
    _values ??= UniversalBle.characteristicValueStream(id, _options.txCharacteristicUuid.toLowerCase()).listen(_received.push);
    await UniversalBle.subscribeNotifications(id, _options.serviceUuid, _options.txCharacteristicUuid);
  }

  @override
  Future<void> disconnect() async {
    if (!_connected) return;
    await UniversalBle.disconnect(_target);
    _connected = false;
    _states.add(ConnectionState.disconnected);
  }

  @override
  Future<Uint8List?> read({Duration? timeout}) => _received.pop(timeout: timeout);

  /// Android grants a 7.5 to 15 ms connection interval on this request and
  /// keeps 30 to 50 ms without it. The other platforms have no such call, and
  /// the plugin's error for them is ignored.
  @override
  Future<void> requestHighThroughput() async {
    try {
      await UniversalBle.requestConnectionPriority(_target, BleConnectionPriority.highPerformance);
    } catch (_) {}
  }

  @override
  Future<void> write(Uint8List bytes) async {
    if (!_connected) {
      throw StateError('Peripheral is not connected.');
    }
    final chunk = _mtu < 1 ? 1 : _mtu;
    var offset = 0;
    while (offset < bytes.length) {
      final end = offset + chunk < bytes.length ? offset + chunk : bytes.length;
      // Only the last value of a call is acknowledged. The device confirms
      // it after it has taken the values before it, so the call is paced as
      // a whole and not one value at a time.
      await UniversalBle.write(_target, _options.serviceUuid, _options.rxCharacteristicUuid, bytes.sublist(offset, end), withoutResponse: end != bytes.length);
      offset = end;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (_connected) {
      try {
        await disconnect().timeout(const Duration(seconds: 5));
      } catch (_) {
        // Teardown must not throw; the cleanup below still runs.
      }
    } else {
      await _abortConnect();
    }
    await _values?.cancel();
    await _connection?.cancel();
    _scanner.unregister(_initial.id);
    _received.close(BleTransportException('The peripheral has been closed.'));
    await _states.close();
  }

  Future<void> _abortConnect() async {
    try {
      await UniversalBle.disconnect(_target).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Best effort; the attempt already failed.
    }
  }

  static bool _sameUuid(String a, String b) => a.toLowerCase() == b.toLowerCase();
}
