// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:blueconnect_dfu/blueconnect_dfu.dart';
import 'package:cbor/simple.dart';

/// The device answered an MCUmgr request with an error. [group] is null for
/// one of MCUmgr's general codes, and otherwise the number of the group whose
/// own code [code] is.
final class McuMgrException implements Exception {
  const McuMgrException(this.code, [this.group]);

  final int code;
  final int? group;

  @override
  String toString() => group == null ? 'MCUmgr error $code' : 'MCUmgr group $group error $code';
}

/// The device's reply was not an MCUmgr frame for the request sent.
final class McuMgrFrameException implements Exception {
  const McuMgrFrameException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Sends MCUmgr requests through a [McuMgrLink] and returns the replies. A
/// request is an 8-byte SMP header and a CBOR map, and so is its reply.
///
/// The header carries SMP version 2, so a group's own error comes back in an
/// `err` map with the group's number. A general error comes back in `rc`.
final class McuMgrClient {
  McuMgrClient(this._link);

  static const _read = 0;
  static const _write = 2;
  static const _version = 1;
  static const _headerLength = 8;

  final McuMgrLink _link;
  int _sequence = 0;

  /// Sends a read request for [command] of [group] and returns the reply's map.
  Future<Map<Object?, Object?>> read(int group, int command, [Map<String, Object?> body = const {}]) =>
      _request(_read, group, command, body);

  /// Sends a write request for [command] of [group] and returns the reply's map.
  Future<Map<Object?, Object?>> write(int group, int command, [Map<String, Object?> body = const {}]) =>
      _request(_write, group, command, body);

  Future<Map<Object?, Object?>> _request(int operation, int group, int command, Map<String, Object?> body) async {
    final payload = cbor.encode(body);
    final sequence = _sequence;
    _sequence = (_sequence + 1) & 0xff;
    final frame = Uint8List(_headerLength + payload.length);
    ByteData.sublistView(frame)
      ..setUint8(0, _version << 3 | operation)
      ..setUint16(2, payload.length)
      ..setUint16(4, group)
      ..setUint8(6, sequence)
      ..setUint8(7, command);
    frame.setRange(_headerLength, frame.length, payload);

    final reply = await _link.exchange(frame);
    if (reply.length < _headerLength) throw const McuMgrFrameException('The device returned a frame shorter than an MCUmgr header.');
    final header = ByteData.sublistView(reply);
    final length = header.getUint16(2);
    // A reply's operation is its request's plus one.
    if (reply[0] & 7 != operation + 1 || header.getUint16(4) != group || reply[6] != sequence || reply[7] != command) {
      throw const McuMgrFrameException('The device returned a reply to a different MCUmgr request.');
    }
    if (reply.length < _headerLength + length) throw const McuMgrFrameException('The device returned an MCUmgr frame that is cut short.');
    final Object? decoded;
    try {
      decoded = cbor.decode(Uint8List.sublistView(reply, _headerLength, _headerLength + length));
    } on Exception {
      throw const McuMgrFrameException('The device returned an MCUmgr reply that is not CBOR.');
    }
    if (decoded is! Map) throw const McuMgrFrameException('The device returned an MCUmgr reply that is not a map.');
    final error = decoded['err'];
    if (error is Map) throw McuMgrException((error['rc'] as int?) ?? 0, error['group'] as int?);
    final code = decoded['rc'];
    if (code is int && code != 0) throw McuMgrException(code);
    return decoded;
  }
}
