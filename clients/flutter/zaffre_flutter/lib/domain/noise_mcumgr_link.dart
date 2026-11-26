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
/// The session is opened by [_open] when a frame is first sent, and again
/// after the device has reset into new firmware. [_open] finds the device in
/// the scan list, so a device that has changed its address is still reached.
final class NoiseMcuMgrLink implements McuMgrLink {
  NoiseMcuMgrLink(this._open);

  final Future<VerdigrisPeripheral> Function() _open;
  final _disconnections = StreamController<void>.broadcast();
  VerdigrisPeripheral? _session;
  Future<VerdigrisPeripheral>? _opening;
  StreamSubscription<ConnectionState>? _watch;

  @override
  int get maxFrameLength => VerdigrisPeripheral.maxMcuMgrFrame;

  @override
  Stream<void> get disconnections => _disconnections.stream;

  @override
  Future<Uint8List> exchange(Uint8List frame) async {
    final verdigris = await _connected();
    try {
      return await verdigris.mcuMgr(frame);
    } on VerdigrisException {
      rethrow;
    } catch (_) {
      // The link failed. The next frame opens a new session.
      await _drop(verdigris);
      rethrow;
    }
  }

  @override
  Future<void> connect() => _connected();

  @override
  Future<void> release() async {
    final verdigris = _session;
    if (verdigris != null) await _drop(verdigris);
  }

  /// The open session, or a new one.
  Future<VerdigrisPeripheral> _connected() async {
    final session = _session;
    if (session != null) return session;
    final opening = _opening;
    if (opening != null) return opening;
    final pending = _open();
    _opening = pending;
    try {
      final verdigris = await pending;
      _session = verdigris;
      _watch = verdigris.peripheral.states.where((s) => s == ConnectionState.disconnected).listen((_) => unawaited(_drop(verdigris)));
      return verdigris;
    } finally {
      _opening = null;
    }
  }

  /// Closes the session and reports the disconnection, which the update
  /// sequence waits for after it has reset the device.
  Future<void> _drop(VerdigrisPeripheral verdigris) async {
    if (!identical(_session, verdigris)) return;
    _session = null;
    await _watch?.cancel();
    _watch = null;
    await verdigris.close();
    _disconnections.add(null);
  }
}
