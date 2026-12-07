// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import '../data/registration_repository.dart';
import '../data/selected_device.dart';
import 'device_models.dart';
import 'device_session.dart';
import 'toasts.dart';

/// Runs one command at a time against the selected device. A command uses the
/// session the user opened on the device's page when there is one. Otherwise
/// it looks the device up in the scan list, opens its own connection, runs,
/// disconnects, and releases the peripheral.
final class CommandRunner extends ChangeNotifier {
  CommandRunner(this._scanner, this._options, this._registrations, this._selected, this._session, this._toasts);

  final BleScanner _scanner;
  /// The options a session is created with, read when one is created. The
  /// link log changes the value.
  final ValueListenable<BlueConnectOptions> _options;
  final RegistrationRepository _registrations;
  final SelectedDevice _selected;
  final DeviceSession _session;
  final Toasts _toasts;
  bool _busy = false;
  final Map<Tier, String> _registerResult = {};

  bool get isBusy => _busy;

  /// The registration card's result line.
  String registerResult(Tier tier) => _registerResult[tier] ?? '';

  /// Find the selected device, connect, run [body], and close the session,
  /// which disconnects.
  Future<T> _once<T>(LinkSecurity security, Future<T> Function(SecurePeripheral) body) async {
    final peripheral = _scanner.createPeripheral(await _selected.find());
    final secure = SecurePeripheral(peripheral, _options.value, security);
    try {
      await peripheral.connect();
      return await body(secure);
    } finally {
      await secure.close();
    }
  }

  /// A command on the open session, or on a session of the app's registration
  /// with the selected device in the tier. A failure becomes an error toast, and null is returned.
  Future<T?> run<T>(Tier tier, Future<T> Function(SecurePeripheral) body) async {
    if (_busy) return null;
    _setBusy(true);
    try {
      final open = _session.peripheral(_selected.id);
      if (open != null) {
        // A session has one tier, and the device checks each command
        // against it.
        if (_session.tier != tier) {
          throw StateError('The open session is ${_session.tier?.key} privilege. Disconnect to run a ${tier.key} privilege command.');
        }
        return await body(open);
      }
      return await _once(await _registrations.security(_selected.id, tier), body);
    } catch (e) {
      debugPrint("Command failed against '${_selected.name ?? ''}': $e");
      _toasts.error(describe(e));
      return null;
    } finally {
      _setBusy(false);
    }
  }

  /// Runs [body] with the runner marked busy, for work that opens its own
  /// sessions. A failure becomes an error toast.
  Future<void> exclusive(Future<void> Function() body) async {
    if (_busy) return;
    _setBusy(true);
    try {
      await body();
    } catch (e) {
      debugPrint("Failed against '${_selected.name ?? ''}': $e");
      _toasts.error(describe(e));
    } finally {
      _setBusy(false);
    }
  }

  /// The ceremony: an XX session that accepts any device key, then `Register`, then
  /// the button on the board. On Ack the device key is pinned for the tier and
  /// the selection moves to the device id.
  Future<void> register(Tier tier) async {
    if (_busy) return;
    _setBusy(true);
    final button = DeviceModels.confirmButton(tier);
    _registerResult[tier] = 'Press $button on the device to confirm…';
    notifyListeners();
    try {
      // Registration needs its own connection, and the device accepts one.
      await _session.close();
      final device = await _selected.find();
      final key = await _once(_registrations.registrationSecurity(tier), (v) {
        // The marker a hardware test watches for to confirm over USB.
        debugPrint('ZAFFRE-REGISTER: armed ${tier.key}');
        return v.register(tier.privilege);
      });
      final id = await _registrations.record(tier, key, _advertisedName(device));
      _selected.select(id, device.localName);
      _registerResult[tier] = '';
    } on CommandException catch (e) {
      if (e.status == Status.STATUS_UNAUTHENTICATED) {
        _registerResult[tier] = e.detail != null
            ? 'Registration not confirmed: ${e.detail}'
            : 'Registration not confirmed. Press $button on the device and try again.';
      } else {
        _registerResult[tier] = '';
        _toasts.error(describe(e));
      }
    } catch (e) {
      _registerResult[tier] = '';
      _toasts.error(describe(e));
    } finally {
      _setBusy(false);
    }
  }

  /// The name to store for a device: the name it advertised, or null when it
  /// advertised none, which leaves the name the app already has.
  String? _advertisedName(Advertisement device) =>
      device.localName == BlueConnectConstants.anonymousDeviceName ? null : device.localName;

  /// A scanned credential for the tier's card. An `SGNE1` card enrolls the low
  /// tier over the air. An `SGNK1` credential is installed with no traffic.
  /// Anything else is refused. The device the credential names becomes the
  /// selected device.
  Future<void> provision(Tier tier, String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      _toasts.error('Paste the SGNK1 payload first.');
      return;
    }
    final card = NoiseEnrollmentPayload.parse(trimmed);
    if (card != null) {
      if (tier != Tier.low) {
        _toasts.warning('An enrollment QR enrolls the low tier. Scan it on the low card.');
        return;
      }
      await _enroll(card);
      return;
    }
    final credential = NoiseQrPayload.parse(trimmed);
    if (credential == null) {
      _toasts.error('That is not a BlueConnect Noise credential (SGNK1) or enrollment (SGNE1) payload.');
      return;
    }
    final payloadTier = credential.tier == PrivilegeLevel.high ? Tier.high : Tier.low;
    if (payloadTier != tier) {
      _toasts.warning('That QR is the ${payloadTier.key} Noise credential. Scan it on the ${payloadTier.key} card.');
      return;
    }
    try {
      // The key is checked before it is stored.
      await LinkIdentity.fromPrivateKey(credential.appPrivateKey);
      final id = await _registrations.record(tier, credential.devicePublicKey, credential.deviceName,
          origin: CredentialOrigin.provisioned, identity: credential.appPrivateKey);
      _selected.select(id, BlueConnectConstants.displayName(credential.deviceName));
    } catch (e) {
      _toasts.error(describe(e));
    }
  }

  /// One IK session as the enrollment key, with the device key from the
  /// card pinned, carrying `Enroll` with the low identity's public key. The
  /// enrollment key is used for this call and never stored.
  Future<void> _enroll(NoiseEnrollmentPayload card) async {
    if (_busy) return;
    _setBusy(true);
    try {
      await _session.close();
      final device = await _selected.find();
      final enrollmentIdentity = await LinkIdentity.fromPrivateKey(card.enrollmentPrivateKey);
      final security = LinkSecurity(enrollmentIdentity, card.devicePublicKey);
      final lowPublicKey = _registrations.publicKey(Tier.low);
      await _once(security, (v) => v.enroll(lowPublicKey));
      final id = await _registrations.record(Tier.low, card.devicePublicKey, card.deviceName ?? _advertisedName(device),
          origin: CredentialOrigin.enrolled);
      _selected.select(id, device.localName);
    } catch (e) {
      debugPrint("Enrollment failed against '${_selected.name ?? ''}': $e");
      _toasts.error(describe(e));
    } finally {
      _setBusy(false);
    }
  }

  /// Sends `Unregister` on the pinned session, then deletes the local registration even
  /// if the call failed. The board can be cleared by its button or over USB,
  /// and a registration the device no longer holds would block the next session.
  /// Unregister is complete when the app's record is cleared, because the app then
  /// holds no key for the tier. A failed call shows a warning toast, which
  /// reports only that the device's slot was not cleared.
  Future<void> unregister(Tier tier) async {
    if (_busy) return;
    final id = _selected.id;
    if (id == null || _registrations.registration(id, tier) == null) {
      _toasts.error('Not registered.');
      return;
    }
    _setBusy(true);
    try {
      await _session.close();
      await _once(await _registrations.security(id, tier), (v) => v.unregister());
    } catch (e) {
      debugPrint('Device-side unregister (${tier.logName}) failed; clearing the local registration anyway: $e');
      _toasts.warning('Unregistered. Device not reached.');
    } finally {
      _setBusy(false);
    }
    await _registrations.clear(id, tier);
    _registerResult[tier] = '';
    notifyListeners();
  }

  /// Opens the session that commands then use, in the high tier when the app
  /// is registered in it and in the low tier otherwise. A failure becomes an
  /// error toast.
  Future<void> connect() async {
    final registered = _selected.registered;
    final tier = registered?.high != null ? Tier.high : (registered?.low != null ? Tier.low : null);
    if (tier == null) {
      _toasts.error('Not registered.');
      return;
    }
    await exclusive(() => _session.open(tier));
  }

  Future<void> disconnect() => exclusive(_session.close);

  void _setBusy(bool value) {
    _busy = value;
    notifyListeners();
  }
}
