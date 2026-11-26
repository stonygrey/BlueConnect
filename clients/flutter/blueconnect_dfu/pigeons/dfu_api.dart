// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT
//
// The Pigeon definition of the plugin's two interfaces. Regenerate the Dart,
// Swift, and Kotlin files with `dart run pigeon --input pigeons/dfu_api.dart`
// from clients/flutter/blueconnect_dfu.
//
// Nordic's MCUmgr library runs on the host. The Noise session is in Dart. The
// host therefore calls Dart to send each MCUmgr frame, and Dart returns the
// frame the device replied with.

import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/messages.g.dart',
    swiftOut: 'ios/blueconnect_dfu/Sources/blueconnect_dfu/Messages.g.swift',
    kotlinOut: 'android/src/main/kotlin/com/stonygrey/blueconnect_dfu/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.stonygrey.blueconnect_dfu'),
    dartPackageName: 'blueconnect_dfu',
    copyrightHeader: 'pigeons/copyright.txt',
  ),
)
/// The version and hash in a signed image's MCUboot header and TLV area.
class ImageMessage {
  ImageMessage({required this.version, required this.hash});
  String version;
  Uint8List hash;
}

/// The image a device is running.
class RunningImageMessage {
  RunningImageMessage({this.version, required this.hash});
  String? version;
  Uint8List hash;
}

/// The steps of an update, as the page names them.
enum UpdateStepMessage { checking, uploading, testing, resetting, confirming }

/// Dart to host.
@HostApi()
abstract class DfuHostApi {
  /// Reads a signed image's header. Fails for any other file.
  ImageMessage parseImage(Uint8List image);

  /// Reads the device's image list and returns the running image.
  @async
  RunningImageMessage readRunning();

  /// Runs Nordic's update sequence. Returns null when it completed, and
  /// otherwise the reason it stopped. A frame longer than [maxFrameLength]
  /// is not passed to Dart: the library is told to send shorter upload chunks.
  @async
  String? update(Uint8List image, int maxFrameLength);

  /// Stops a running update.
  void cancel();

  /// Dart reports that the Noise session's connection closed. The library's
  /// reset step waits for this.
  void disconnected();
}

/// Host to Dart.
@FlutterApi()
abstract class DfuFlutterApi {
  /// Sends one MCUmgr frame on the Noise session, which is opened first if
  /// none is open, and returns the reply frame.
  @async
  Uint8List exchange(Uint8List frame);

  /// Opens the Noise session if none is open.
  @async
  void connect();

  /// Closes the Noise session.
  void release();

  void stepChanged(UpdateStepMessage step);

  void uploadProgress(int bytesSent, int imageLength);
}
