// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import 'pairing_repository.dart';

/// The device selected on the Devices tab, which every other tab works with.
///
/// The scanner keeps a paired device under one id, so a paired selection
/// survives address changes and is restored when the app next starts. A device
/// the app is not paired with gets a new id after each address change.
final class SelectedDevice extends ChangeNotifier {
  SelectedDevice(this._scanner, this._pairings) {
    _pairings.addListener(notifyListeners);
  }

  /// How recently a device must have advertised to be connected to without
  /// waiting for it to advertise again, and how long that wait is.
  static const _seenWithin = Duration(seconds: 5);
  static const _findTimeout = Duration(seconds: 5);

  final BleScanner _scanner;
  final PairingRepository _pairings;
  String? _id;

  /// The name the device advertised when it was selected.
  String _advertisedName = '';

  /// The scanner's id for the selected device; null when none is selected.
  String? get id => _id;

  /// The app's record of the selected device; null when the app is not
  /// paired with it.
  PairedDevice? get paired => _pairings.device(_id);

  /// The name to show; null when no device is selected. A paired device
  /// shows the name it advertised when it was paired.
  String? get name => _id == null ? null : paired?.displayName ?? _advertisedName;

  /// Selects the last selected paired device again, once the pairings are
  /// loaded. Completes with the device, or null when there is none.
  Future<PairedDevice?> restore() async {
    final device = _pairings.device(await _pairings.selectedId());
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
    if (_pairings.device(id) != null) _pairings.setSelectedId(id);
    notifyListeners();
  }

  /// Completes with the selected device's latest advertisement, to connect
  /// to. Throws when nothing is selected, or when the device is not
  /// advertising.
  ///
  /// A paired device is found by its id, which the scanner works out from its
  /// tokens. An unpaired device that was selected by a name with a serial
  /// number is also found by that name, because its id is its address, and
  /// the address changes when pairing mode starts or ends.
  Future<Advertisement> find() async {
    final id = _id;
    if (id == null) {
      throw StateError('No device is selected. Select one on the Devices tab.');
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
    final paired = this.paired;
    if (paired != null) {
      throw BleTransportException(
          '${paired.displayName} is not advertising to this app. It may be out of range, or it may have been reset. To pair again, unpair on the Noise tab first.');
    }
    // An unpaired device has a new id after it changes address, so a
    // selection that has stopped advertising is dropped, and the user
    // selects the device again.
    final name = _advertisedName;
    _id = null;
    notifyListeners();
    throw BleTransportException('$name is no longer advertising. Select a device on the Devices tab.');
  }

  /// The newest advertisement that carries the selected name, for an unpaired
  /// selection whose name has a serial number. The selection moves to its id.
  Advertisement? _findByName() {
    if (paired != null || _advertisedName == BlueConnectConstants.anonymousDeviceName) return null;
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
