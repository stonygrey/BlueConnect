// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import 'package:blueconnect_native/blueconnect_native.dart';

import '../abstractions/advertisement.dart';
import '../abstractions/ble_peripheral.dart';
import '../abstractions/exceptions.dart';
import '../core/receive_queue.dart';
import 'backend_scanner.dart';

/// One GATT connection through the blueconnect_native plugin: AndroidPeripheral
/// on Android and CoreBluetoothPeripheral on iOS and macOS. The native
/// peripheral connects with the retry policy, writes, and reports its states.
/// This class holds its handle, and queues the values the plugin passes on
/// for [read], which takes a timeout in Dart.
base class BackendPeripheral implements BlePeripheral {
  BackendPeripheral(this._scanner, this._host, this._handle, this._initial, this._created);

  final BackendScanner _scanner;
  final BlueConnectHostApi _host;
  final int _handle;

  /// The advertisement this peripheral was created from.
  final Advertisement _initial;

  /// The plugin's createPeripheral call. Each later call waits for it.
  final Future<void> _created;
  final _received = ReceiveQueue();
  final _states = StreamController<ConnectionState>.broadcast();
  bool _connected = false;
  bool _disconnecting = false;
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
    await _created;
    _mtu = await BackendScanner.guarded(() => _host.connect(_handle));
    _connected = true;
  }

  @override
  Future<void> disconnect() async {
    if (!_connected) return;
    _disconnecting = true;
    try {
      await BackendScanner.guarded(() => _host.disconnect(_handle));
    } finally {
      _disconnecting = false;
      _connected = false;
    }
  }

  @override
  Future<Uint8List?> read({Duration? timeout}) => _received.pop(timeout: timeout);

  @override
  Future<void> write(Uint8List bytes) async {
    if (!_connected) {
      throw StateError('Peripheral is not connected.');
    }
    await BackendScanner.guarded(() => _host.write(_handle, bytes));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _created;
      await BackendScanner.guarded(() => _host.close(_handle));
    } catch (_) {
      // The native peripheral was never created, or its teardown failed. The
      // handle is released below either way.
    } finally {
      _connected = false;
      _scanner.release(_handle);
      _received.close(BleTransportException('The peripheral has been closed.'));
      await _states.close();
    }
  }

  /// A connection state the native peripheral reported. A disconnect that
  /// [disconnect] did not ask for fails the pending and later reads.
  void stateChanged(ConnectionState state) {
    if (_closed) return;
    final lost = state == ConnectionState.disconnected && _connected && !_disconnecting;
    _connected = state == ConnectionState.connected;
    _states.add(state);
    if (lost) _received.close(BleTransportException('Peripheral disconnected.'));
  }

  /// A value the native peripheral received.
  void receive(Uint8List value) => _received.push(value);
}

/// A [BackendPeripheral] on a platform whose native peripheral implements
/// `ThroughputControl`, which is Android.
final class ThroughputBackendPeripheral extends BackendPeripheral implements ThroughputControl {
  ThroughputBackendPeripheral(super._scanner, super._host, super._handle, super._initial, super._created);

  /// Android grants a 7.5 to 15 ms connection interval on this request and
  /// keeps 30 to 50 ms without it.
  @override
  Future<void> requestHighThroughput() => BackendScanner.guarded(() => _host.requestHighThroughput(_handle));
}
