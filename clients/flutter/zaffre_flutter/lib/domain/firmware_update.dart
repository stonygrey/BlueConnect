// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect_dfu/blueconnect_dfu.dart';
import 'package:flutter/foundation.dart';

import 'command_runner.dart';
import 'mcumgr_sessions.dart';
import 'toasts.dart';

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
/// device answers again. Its frames go through a link from [McuMgrSessions], so each one
/// is a command on a high privilege Noise session.
///
/// The confirm is sent on a session opened with the new firmware. If the new
/// firmware cannot open that session, no confirm is sent, and the device goes
/// back to the previous image.
final class FirmwareUpdate extends ChangeNotifier {
  FirmwareUpdate(McuMgrSessions sessions, this._commands, this._toasts) {
    _updater = FirmwareUpdater(sessions.link(reappear: _reappear));
  }

  final CommandRunner _commands;
  final Toasts _toasts;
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
    // The update card keeps a failure as its status. It is also shown as a
    // toast, as every failure of the device is.
    if (status.startsWith('Failed')) _toasts.error(status);
  }

  Future<void> cancel() => _updater.cancel();
}
