// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:blueconnect_dfu/blueconnect_dfu.dart';
import 'package:flutter/foundation.dart';

import '../data/pairing_repository.dart';
import '../data/selected_device.dart';
import 'command_runner.dart';
import 'noise_mcumgr_link.dart';

/// A firmware image the user chose: the file's name, its bytes, and the
/// version and hash in its MCUboot header.
final class FirmwareImage {
  const FirmwareImage(this.name, this.bytes, this.version, this.hash);
  final String name;
  final Uint8List bytes;
  final String version;
  final Uint8List hash;
}

/// Updates the selected device's firmware. Nordic's library, in the
/// `blueconnect_dfu` plugin, uploads the image to the second slot, marks it
/// for one trial start, resets the device, and confirms the image once the
/// device answers again. Its frames go through [NoiseMcuMgrLink], so each one
/// is a command on a high privilege Noise session.
///
/// The confirm is sent on a session opened with the new firmware. If the new
/// firmware cannot open that session, no confirm is sent, and the device goes
/// back to the previous image.
final class FirmwareUpdate extends ChangeNotifier {
  FirmwareUpdate(this._scanner, this._options, this._pairings, this._selected, this._commands) {
    _updater = FirmwareUpdater(NoiseMcuMgrLink(_open));
  }

  final BleScanner _scanner;
  final BlueConnectOptions _options;
  final PairingRepository _pairings;
  final SelectedDevice _selected;
  final CommandRunner _commands;
  late final FirmwareUpdater _updater;

  /// The version the device reported; null before it has been read.
  String? deviceVersion;
  FirmwareImage? image;
  bool isRunning = false;

  /// Upload progress from 0 to 1; null outside the upload.
  double? progress;

  /// The line under the progress bar: the step, the result, or the failure.
  String status = '';

  /// After a reset the device takes time to exchange its image slots and
  /// start advertising. A device that is not found is looked for again until
  /// this time has passed.
  static const _reappear = Duration(seconds: 90);

  /// Reads the MCUboot header of a chosen file. A file that is not a signed
  /// image is refused.
  Future<void> choose(String name, Uint8List bytes) async {
    try {
      final info = await _updater.parseImage(bytes);
      image = FirmwareImage(name, bytes, info.version ?? '', info.hash);
      status = '';
    } on FirmwareUpdateException {
      image = null;
      status = '$name is not a signed firmware image.';
    }
    notifyListeners();
  }

  /// Reads the version of the image the device is running.
  Future<void> readVersion() => _commands.exclusive(() async {
        deviceVersion = (await _updater.readRunning()).version;
        notifyListeners();
      });

  Future<void> start() async {
    final image = this.image;
    if (image == null) return;
    await _commands.exclusive(() async {
      isRunning = true;
      progress = null;
      status = 'Starting';
      notifyListeners();
      try {
        final failure = await _updater.update(
          image.bytes,
          onStep: (step) {
            status = switch (step) {
              UpdateStep.checking => 'Checking the device',
              UpdateStep.uploading => 'Uploading',
              UpdateStep.testing => 'Marking the image for a trial start',
              UpdateStep.resetting => 'Restarting',
              UpdateStep.confirming => 'Confirming',
            };
            progress = step == UpdateStep.uploading ? 0 : null;
            notifyListeners();
          },
          onProgress: (sent, length) {
            progress = sent / length;
            status = 'Uploading ${(progress! * 100).floor()}%';
            notifyListeners();
          },
        );
        progress = null;
        if (failure != null) {
          status = failure == 'Canceled' ? failure : 'Failed: $failure';
          return;
        }
        // The library reports completion when MCUboot has refused the image
        // and started the previous one, so the running image is compared
        // with the one sent.
        status = 'Checking the running image';
        notifyListeners();
        final running = await _updater.readRunning();
        deviceVersion = running.version;
        status = listEquals(running.hash, image.hash)
            ? 'Updated to ${image.version}'
            : 'Failed: the device did not install the image. It is running ${running.version ?? 'an unknown version'}.';
      } finally {
        isRunning = false;
        progress = null;
        notifyListeners();
      }
    });
  }

  Future<void> cancel() => _updater.cancel();

  /// Opens a high privilege session with the selected device.
  Future<VerdigrisPeripheral> _open() async {
    final id = _selected.id;
    if (_pairings.pairing(id, Tier.high) == null) {
      throw StateError('A firmware update needs a high privilege pairing.');
    }
    final security = await _pairings.security(id, Tier.high);
    final started = DateTime.now();
    while (true) {
      VerdigrisPeripheral? verdigris;
      try {
        final peripheral = _scanner.createPeripheral(await _selected.find());
        verdigris = VerdigrisPeripheral(peripheral, _options, security);
        await peripheral.connect();
        if (peripheral case final ThroughputControl control) await control.requestHighThroughput();
        return verdigris;
      } on BlueConnectException catch (e) {
        await verdigris?.close();
        if (e is VerdigrisException || DateTime.now().difference(started) > _reappear) rethrow;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }
}
