// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import '../data/registration_repository.dart';
import '../data/selected_device.dart';
import 'device_session.dart';
import 'noise_mcumgr_link.dart';

/// Makes the links that carry MCUmgr frames to the selected device. Every
/// frame goes through a high privilege Noise session, because the device runs
/// MCUmgr commands for no other session. A link uses the session the user
/// opened on the device's page while that session is open.
final class McuMgrSessions {
  McuMgrSessions(this._scanner, this._options, this._registrations, this._selected, this._session);

  final BleScanner _scanner;
  /// The options a session is created with, read when one is created. The
  /// link log changes the value.
  final ValueListenable<BlueConnectOptions> _options;
  final RegistrationRepository _registrations;
  final SelectedDevice _selected;
  final DeviceSession _session;

  /// A link that opens its session when the first frame is sent. A device
  /// that is not found is looked for again until [reappear] has passed. A
  /// firmware update gives the time a device takes to exchange its image
  /// slots and advertise again. A single command gives none.
  NoiseMcuMgrLink link({Duration reappear = Duration.zero}) => NoiseMcuMgrLink(_held, () => _open(reappear));

  /// The session the user opened with the selected device; null when there
  /// is none. A low privilege session is an error, because the device
  /// accepts one connection, so the link cannot open its own.
  SecurePeripheral? _held() {
    final open = _session.peripheral(_selected.id);
    if (open == null) return null;
    if (_session.tier != Tier.high) {
      throw StateError('The open session is low privilege. Disconnect, and MCUmgr opens a high privilege session.');
    }
    return open;
  }

  Future<SecurePeripheral> _open(Duration reappear) async {
    final id = _selected.id;
    if (_registrations.registration(id, Tier.high) == null) {
      throw StateError('MCUmgr needs a high privilege registration with the device.');
    }
    final security = await _registrations.security(id, Tier.high);
    final started = DateTime.now();
    while (true) {
      SecurePeripheral? secure;
      try {
        final peripheral = _scanner.createPeripheral(await _selected.find());
        secure = SecurePeripheral(peripheral, _options.value, security);
        await peripheral.connect();
        if (peripheral case final ThroughputControl control) await control.requestHighThroughput();
        return secure;
      } on BlueConnectException catch (e) {
        await secure?.close();
        if (e is CommandException || DateTime.now().difference(started) > reappear) rethrow;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }
}
