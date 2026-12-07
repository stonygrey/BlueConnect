// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'advertisement.dart';

enum ConnectionState { disconnected, connected }

/// One GATT connection to a BlueConnect device. [read] returns one ATT value
/// (one notification); [write] sends raw bytes, split at [mtu]. Segmentation
/// is above this in `SegmentLink`.
abstract interface class BlePeripheral {
  Advertisement get advertisement;

  bool get isConnected;

  /// The ATT payload size, already `ATT_MTU - 3`. Zero when not connected.
  int get mtu;

  /// Connects with the retry policy in `BlueConnectOptions`.
  Future<void> connect();

  Future<void> disconnect();

  /// The next received ATT value, or null when [timeout] passes first. A
  /// timed-out read consumes nothing: the next call still gets the next value.
  /// Dart has no task cancellation, so the timeout is part of the call.
  Future<Uint8List?> read({Duration? timeout});

  /// Sends the bytes as ATT values of [mtu] bytes, the last one shorter when
  /// the bytes do not divide evenly, in order. The future completes when the
  /// device has acknowledged the last value. The values before it are sent
  /// without acknowledgement, so several go in one connection event.
  Future<void> write(Uint8List bytes);

  /// Connection state changes, broadcast.
  Stream<ConnectionState> get states;

  /// Disconnects if connected and releases the platform object. Idempotent.
  Future<void> close();
}

/// An optional ability of a peripheral, apart from [BlePeripheral]: the
/// platform lets the app request a short connection interval. A caller tests
/// for it with `if (peripheral case final ThroughputControl control)`.
abstract interface class ThroughputControl {
  /// Requests the shortest connection interval the platform grants, for a
  /// transfer of many messages. The request lasts until the connection
  /// closes.
  Future<void> requestHighThroughput();
}
