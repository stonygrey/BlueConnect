// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/services.dart';

import 'messages.g.dart';

/// Carries MCUmgr frames to a device and back. A frame is an 8-byte SMP header
/// and a CBOR body.
abstract interface class McuMgrLink {
  /// The longest frame the link carries.
  int get maxFrameLength;

  /// Sends one frame and returns the reply frame. Opens the session first if
  /// none is open, which is how the device is reached again after it has
  /// reset.
  Future<Uint8List> exchange(Uint8List frame);

  /// Opens the session if none is open.
  Future<void> connect();

  /// Closes the session.
  Future<void> release();

  /// An event each time the session's connection closes.
  Stream<void> get disconnections;
}

/// The steps of an update.
enum UpdateStep { checking, uploading, testing, resetting, confirming }

/// The version and hash of an image: a file's, or the one a device runs.
final class ImageInfo {
  const ImageInfo(this.version, this.hash);

  /// Null when a device's image list gives no version.
  final String? version;
  final Uint8List hash;
}

/// The update could not be run, or the device answered with an error.
final class FirmwareUpdateException implements Exception {
  const FirmwareUpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Runs Nordic's update sequence on the host: the image is uploaded to the
/// second slot and marked for one trial start, the device is reset, and the
/// image is confirmed once the device answers again. One updater exists at a
/// time, because the host calls back into the one that was created last.
final class FirmwareUpdater implements DfuFlutterApi {
  FirmwareUpdater(this._link) {
    DfuFlutterApi.setUp(this);
    _disconnections = _link.disconnections.listen((_) => unawaited(_host.disconnected()));
  }

  final McuMgrLink _link;
  final _host = DfuHostApi();
  late final StreamSubscription<void> _disconnections;
  void Function(UpdateStep step)? _onStep;
  void Function(int bytesSent, int imageLength)? _onProgress;

  /// Reads a signed image's MCUboot header. Throws for any other file.
  Future<ImageInfo> parseImage(Uint8List image) async {
    try {
      final parsed = await _host.parseImage(image);
      return ImageInfo(parsed.version, parsed.hash);
    } on PlatformException catch (e) {
      throw FirmwareUpdateException(e.message ?? e.code);
    }
  }

  /// The image the device is running.
  Future<ImageInfo> readRunning() async {
    try {
      final running = await _host.readRunning();
      return ImageInfo(running.version, running.hash);
    } on PlatformException catch (e) {
      throw FirmwareUpdateException(e.message ?? e.code);
    }
  }

  /// Sends [image] and runs the update. Returns null when the sequence
  /// completed, and otherwise the reason it stopped.
  ///
  /// The library also reports completion when MCUboot refused the image and
  /// started the previous one. Compare [readRunning] with the image's hash to
  /// find which image the device is running.
  Future<String?> update(
    Uint8List image, {
    void Function(UpdateStep step)? onStep,
    void Function(int bytesSent, int imageLength)? onProgress,
  }) async {
    _onStep = onStep;
    _onProgress = onProgress;
    try {
      return await _host.update(image, _link.maxFrameLength);
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    } finally {
      _onStep = null;
      _onProgress = null;
    }
  }

  /// Stops a running update.
  Future<void> cancel() => _host.cancel();

  void dispose() {
    unawaited(_disconnections.cancel());
    DfuFlutterApi.setUp(null);
  }

  // The host's calls.

  @override
  Future<Uint8List> exchange(Uint8List frame) => _link.exchange(frame);

  @override
  Future<void> connect() => _link.connect();

  @override
  void release() => unawaited(_link.release());

  @override
  void stepChanged(UpdateStepMessage step) => _onStep?.call(UpdateStep.values[step.index]);

  @override
  void uploadProgress(int bytesSent, int imageLength) => _onProgress?.call(bytesSent, imageLength);
}
