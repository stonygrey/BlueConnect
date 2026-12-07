// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:blueconnect/blueconnect.dart';
import 'package:blueconnect_dfu/blueconnect_dfu.dart';
import 'package:flutter/foundation.dart';

/// The link the firmware update plugin sends its MCUmgr frames through. Each
/// frame goes to the device in a `McuMgr` command on a high privilege Noise
/// session, and the command's reply is the frame MCUmgr answered with.
///
/// A frame goes through the session [_held] returns when there is one, which
/// is the session the user opened on the device's page. Otherwise the session
/// is opened by [_open] when a frame is first sent, and again after the
/// device has reset into new firmware. [_open] finds the device in
/// the scan list, so a device that has changed its address is still reached.
final class NoiseMcuMgrLink implements McuMgrLink {
  NoiseMcuMgrLink(this._held, this._open);

  final SecurePeripheral? Function() _held;
  final Future<SecurePeripheral> Function() _open;
  final _disconnections = StreamController<void>.broadcast();
  SecurePeripheral? _session;
  Future<SecurePeripheral>? _opening;
  StreamSubscription<ConnectionState>? _watch;

  /// The held session whose disconnection is being watched for.
  SecurePeripheral? _watched;
  StreamSubscription<ConnectionState>? _heldWatch;

  @override
  int get maxFrameLength => SecurePeripheral.maxMcuMgrFrame;

  @override
  Stream<void> get disconnections => _disconnections.stream;

  @override
  Future<Uint8List> exchange(Uint8List frame) async {
    final held = _held();
    if (held != null) {
      _watchHeld(held);
      return held.mcuMgr(frame);
    }
    final secure = await _connected();
    try {
      return await secure.mcuMgr(frame);
    } on CommandException {
      rethrow;
    } catch (_) {
      // The link failed. The next frame opens a new session.
      await _drop(secure);
      rethrow;
    }
  }

  @override
  Future<void> connect() async {
    final held = _held();
    if (held != null) {
      _watchHeld(held);
    } else {
      await _connected();
    }
  }

  @override
  Future<void> release() async {
    await _heldWatch?.cancel();
    _heldWatch = null;
    _watched = null;
    final secure = _session;
    if (secure != null) await _drop(secure);
  }

  /// Reports the disconnection of a held session, which the update sequence
  /// waits for after it has reset the device. The session is not this link's
  /// to close.
  void _watchHeld(SecurePeripheral held) {
    if (identical(_watched, held)) return;
    _watched = held;
    unawaited(_heldWatch?.cancel());
    _heldWatch = held.peripheral.states.where((s) => s == ConnectionState.disconnected).listen((_) {
      _watched = null;
      _disconnections.add(null);
    });
  }

  /// The open session, or a new one.
  Future<SecurePeripheral> _connected() async {
    final session = _session;
    if (session != null) return session;
    final opening = _opening;
    if (opening != null) return opening;
    final pending = _open();
    _opening = pending;
    try {
      final secure = await pending;
      _session = secure;
      _watch = secure.peripheral.states.where((s) => s == ConnectionState.disconnected).listen((_) => unawaited(_drop(secure)));
      return secure;
    } finally {
      _opening = null;
    }
  }

  /// Closes the session and reports the disconnection, which the update
  /// sequence waits for after it has reset the device.
  Future<void> _drop(SecurePeripheral secure) async {
    if (!identical(_session, secure)) return;
    _session = null;
    await _watch?.cancel();
    _watch = null;
    await secure.close();
    _disconnections.add(null);
  }
}
