// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import '../data/registration_repository.dart';
import '../data/selected_device.dart';

/// The session the user opened with Connect on the device's page. The app has
/// at most one. While it is open, commands, MCUmgr, and a firmware update use
/// it. With no session open, each of them opens a connection for itself.
///
/// The session is closed when the device disconnects, and when another device
/// or none is selected.
final class DeviceSession extends ChangeNotifier {
  DeviceSession(this._scanner, this._options, this._registrations, this._selected) {
    _selected.addListener(_selectionChanged);
  }

  final BleScanner _scanner;
  /// The options a session is created with, read when one is created. The
  /// link log changes the value.
  final ValueListenable<BlueConnectOptions> _options;
  final RegistrationRepository _registrations;
  final SelectedDevice _selected;
  SecurePeripheral? _peripheral;
  StreamSubscription<ConnectionState>? _watch;

  /// Called when the session ends because the device disconnected, and not
  /// when [close] ends it.
  void Function()? onLost;
  String? _deviceId;
  Tier? _tier;

  /// The id of the device the session is with; null when none is open.
  String? get deviceId => _deviceId;

  /// The tier of the registration the session was opened with.
  Tier? get tier => _tier;

  /// The open session when it is with the device [id]; null otherwise.
  SecurePeripheral? peripheral(String? id) => id != null && id == _deviceId ? _peripheral : null;

  /// Connects to the selected device and runs the Noise handshake with the
  /// app's registration in [tier], so that a registration the device does not have
  /// fails here.
  Future<void> open(Tier tier) async {
    await close();
    final id = _selected.id;
    final security = await _registrations.security(id, tier);
    final secure = SecurePeripheral(_scanner.createPeripheral(await _selected.find()), _options.value, security);
    try {
      await secure.peripheral.connect();
      await secure.establish();
    } catch (_) {
      await secure.close();
      rethrow;
    }
    _peripheral = secure;
    _deviceId = id;
    _tier = tier;
    _watch = secure.peripheral.states.where((s) => s == ConnectionState.disconnected).listen((_) => unawaited(_release(secure, lost: true)));
    notifyListeners();
  }

  Future<void> close() async {
    final secure = _peripheral;
    if (secure != null) await _release(secure);
  }

  void _selectionChanged() {
    if (_deviceId != null && _selected.id != _deviceId) unawaited(close());
  }

  /// Closes [secure] when it is the open session. A session that was replaced
  /// while the call was waiting is left alone.
  Future<void> _release(SecurePeripheral secure, {bool lost = false}) async {
    if (!identical(_peripheral, secure)) return;
    _peripheral = null;
    _deviceId = null;
    _tier = null;
    await _watch?.cancel();
    _watch = null;
    notifyListeners();
    if (lost) onLost?.call();
    await secure.close();
  }
}
