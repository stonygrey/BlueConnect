// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import 'registration_repository.dart';

/// The device selected in the device list, which every other page works with.
///
/// The scanner keeps a registered device under one id, so a registered selection
/// survives address changes and is restored when the app next starts. A device
/// the app is not registered with gets a new id after each address change.
final class SelectedDevice extends ChangeNotifier {
  SelectedDevice(this._scanner, this._registrations) {
    _registrations.addListener(notifyListeners);
  }

  /// How recently a device must have advertised to be connected to without
  /// waiting for it to advertise again, and how long that wait is.
  static const _seenWithin = Duration(seconds: 5);
  static const _findTimeout = Duration(seconds: 5);

  final BleScanner _scanner;
  final RegistrationRepository _registrations;
  String? _id;

  /// The name the device advertised when it was selected.
  String _advertisedName = '';
  int _model = 0;

  /// The model code of the selected device's latest advertisement; 0 when
  /// none has been received.
  int get model => _model;

  /// Reads the model code from the scanner's entry for the selected device.
  /// The code is kept while the device is connected and not advertising.
  void refreshModel() {
    final id = _id;
    final seen = id == null ? null : _scanner.current(id);
    if (seen != null && seen.model != _model) {
      _model = seen.model;
      notifyListeners();
    }
  }

  /// The scanner's id for the selected device; null when none is selected.
  String? get id => _id;

  /// The app's record of the selected device; null when the app is not
  /// registered with it.
  RegisteredDevice? get registered => _registrations.device(_id);

  /// The name to show; null when no device is selected. A registered device
  /// shows the name it advertised when it was registered.
  String? get name => _id == null ? null : registered?.displayName ?? _advertisedName;

  /// Selects the last selected registered device again, once the registrations are
  /// loaded. Completes with the device, or null when there is none.
  Future<RegisteredDevice?> restore() async {
    final device = _registrations.device(await _registrations.selectedId());
    if (device != null && _id == null) {
      _id = device.id;
      notifyListeners();
    }
    return device;
  }

  /// Selects a device by the id the scanner lists it under.
  void select(String id, String name) {
    _id = id;
    _advertisedName = name;
    _model = _scanner.current(id)?.model ?? 0;
    if (_registrations.device(id) != null) _registrations.setSelectedId(id);
    notifyListeners();
  }

  /// Completes with the selected device's latest advertisement, to connect
  /// to. Throws when nothing is selected, or when the device is not
  /// advertising.
  ///
  /// A registered device is found by its id, which the scanner works out from its
  /// tokens. An unregistered device that was selected by a name with a serial
  /// number is also found by that name, because its id is its address, and
  /// the address changes when registration mode starts or ends.
  Future<Advertisement> find() async {
    final id = _id;
    if (id == null) {
      throw StateError('No device is selected. Select one in the device list.');
    }
    final now = DateTime.now();
    final seen = _scanner.current(id);
    if (seen != null && now.difference(seen.timestamp) <= _seenWithin) return seen;
    final named = _findByName();
    if (named != null) return named;
    if (await _scanner.seenSince(id, now, _findTimeout)) {
      final heard = _scanner.current(id);
      if (heard != null) return heard;
    }
    final renamed = _findByName();
    if (renamed != null) return renamed;
    final registered = this.registered;
    if (registered != null) {
      throw BleTransportException(
          '${registered.displayName} is not advertising to this app. It may be out of range, or it may have been reset. To register again, unregister on the Security page first.');
    }
    // An unregistered device has a new id after it changes address, so a
    // selection that has stopped advertising is dropped, and the user
    // selects the device again.
    final name = _advertisedName;
    _id = null;
    notifyListeners();
    throw BleTransportException('$name is no longer advertising. Select a device in the device list.');
  }

  /// The newest advertisement that carries the selected name, for an unregistered
  /// selection whose name has a serial number. The selection moves to its id.
  Advertisement? _findByName() {
    if (registered != null || _advertisedName == BlueConnectConstants.anonymousDeviceName) return null;
    final now = DateTime.now();
    Advertisement? found;
    for (final a in _scanner.peripherals) {
      if (a.localName != _advertisedName || now.difference(a.timestamp) > _seenWithin) continue;
      if (found == null || a.timestamp.isAfter(found.timestamp)) found = a;
    }
    if (found != null && found.id != _id) {
      _id = found.id;
      notifyListeners();
    }
    return found;
  }
}
