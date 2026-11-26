// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import '../data/pairing_repository.dart';
import '../data/selected_device.dart';
import 'toasts.dart';

/// Runs one Verdigris command at a time against the selected device: each
/// command looks the device up in the scan list, opens its own connection,
/// runs, disconnects, and releases the peripheral.
final class CommandRunner extends ChangeNotifier {
  CommandRunner(this._scanner, this._options, this._pairings, this._selected, this._toasts);

  final BleScanner _scanner;
  final BlueConnectOptions _options;
  final PairingRepository _pairings;
  final SelectedDevice _selected;
  final Toasts _toasts;
  bool _busy = false;
  final Map<Tier, bool> _ledOn = {};
  final Map<Tier, String> _pairResult = {};

  bool get isBusy => _busy;

  /// LED 1 as last reported by the device, per tier page; absent until read.
  bool? ledOn(Tier tier) => _ledOn[tier];

  /// The pairing card's result line.
  String pairResult(Tier tier) => _pairResult[tier] ?? '';

  /// Find the selected device, connect, run [body], disconnect, close. The
  /// connection is never kept between commands.
  Future<T> _session<T>(LinkSecurity security, Future<T> Function(VerdigrisPeripheral) body) async {
    final peripheral = _scanner.createPeripheral(await _selected.find());
    final verdigris = VerdigrisPeripheral(peripheral, _options, security);
    try {
      await peripheral.connect();
      final result = await body(verdigris);
      await peripheral.disconnect();
      return result;
    } finally {
      await verdigris.close();
    }
  }

  /// A command on the session of the app's pairing with the selected device
  /// in the tier. A failure becomes an error toast, and null is returned.
  Future<T?> run<T>(Tier tier, Future<T> Function(VerdigrisPeripheral) body) async {
    if (_busy) return null;
    _setBusy(true);
    try {
      return await _session(await _pairings.security(_selected.id, tier), body);
    } catch (e) {
      debugPrint("Verdigris command failed against '${_selected.name ?? ''}': $e");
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

  Future<void> readLed(Tier tier) async {
    final on = await run(tier, (v) => v.getLed());
    if (on != null) {
      _ledOn[tier] = on;
      notifyListeners();
    }
  }

  /// Tap on the LED: read it when unknown, otherwise switch it.
  Future<void> tapLed(Tier tier) async {
    final current = _ledOn[tier];
    if (current == null) {
      await readLed(tier);
      return;
    }
    final on = await run(tier, (v) => v.setLed(!current));
    if (on != null) {
      _ledOn[tier] = on;
      notifyListeners();
    }
  }

  /// The ceremony: an XX session that accepts any device key, then `Pair`, then
  /// the button on the board. On Ack the device key is pinned for the tier and
  /// the selection moves to the device id.
  Future<void> pair(Tier tier) async {
    if (_busy) return;
    _setBusy(true);
    _pairResult[tier] = 'Press ${tier.button} on the device to confirm…';
    notifyListeners();
    try {
      final device = await _selected.find();
      final key = await _session(_pairings.pairingSecurity(tier), (v) {
        // The marker a hardware test watches for to confirm over USB.
        debugPrint('ZAFFRE-PAIR: armed ${tier.key}');
        return v.pair(tier.privilege);
      });
      final id = await _pairings.record(tier, key, _advertisedName(device));
      _selected.select(id, device.localName);
      _pairResult[tier] = '';
    } on VerdigrisException catch (e) {
      if (e.status == Status.STATUS_UNAUTHENTICATED) {
        _pairResult[tier] = e.detail != null
            ? 'Pairing not confirmed: ${e.detail}'
            : 'Pairing not confirmed. Press ${tier.button} on the device and try again.';
      } else {
        _pairResult[tier] = '';
        _toasts.error(describe(e));
      }
    } catch (e) {
      _pairResult[tier] = '';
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
      final id = await _pairings.record(tier, credential.devicePublicKey, credential.deviceName,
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
      final device = await _selected.find();
      final enrollmentIdentity = await LinkIdentity.fromPrivateKey(card.enrollmentPrivateKey);
      final security = LinkSecurity(enrollmentIdentity, card.devicePublicKey);
      final lowPublicKey = _pairings.publicKey(Tier.low);
      await _session(security, (v) => v.enroll(lowPublicKey));
      final id = await _pairings.record(Tier.low, card.devicePublicKey, card.deviceName ?? _advertisedName(device),
          origin: CredentialOrigin.enrolled);
      _selected.select(id, device.localName);
    } catch (e) {
      debugPrint("Enrollment failed against '${_selected.name ?? ''}': $e");
      _toasts.error(describe(e));
    } finally {
      _setBusy(false);
    }
  }

  /// Sends `Unpair` on the pinned session, then deletes the local pairing even
  /// if the call failed. The board can be cleared by its button or over USB,
  /// and a pairing the device no longer holds would block the next session.
  Future<void> unpair(Tier tier) async {
    if (_busy) return;
    final id = _selected.id;
    if (id == null || _pairings.pairing(id, tier) == null) {
      _toasts.error('Not paired.');
      return;
    }
    _setBusy(true);
    try {
      await _session(await _pairings.security(id, tier), (v) => v.unpair());
    } catch (e) {
      debugPrint('Device-side unpair (${tier.logName}) failed; clearing the local pairing anyway: $e');
    } finally {
      _setBusy(false);
    }
    await _pairings.clear(id, tier);
    _pairResult[tier] = '';
    notifyListeners();
  }

  void _setBusy(bool value) {
    _busy = value;
    notifyListeners();
  }
}
