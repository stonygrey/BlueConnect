// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import 'segment_header.dart';

/// One `_BLE_IO` line, from the prefix to the end of the hex, and the local
/// time at which it was logged.
final class IoLine {
  const IoLine(this.time, this.text);

  final DateTime time;
  final String text;
}

/// The device I/O log lines, in the format `zaffre trace` parses. Lines go
/// through [sink], which defaults to `print`. Android's logcat cuts a line near 4 KB,
/// so the largest frames lose the end of their hex there.
///
/// [lines] has each `_BLE_IO` line whole, with its time, and none of the
/// other lines that go to [sink].
abstract final class IoLog {
  static const prefix = '_BLE_IO';

  static void Function(String line) sink = print;

  static final _lines = StreamController<IoLine>.broadcast();

  /// Every `_BLE_IO` line that is logged while the stream has a listener, by
  /// any link in the isolate, in the order in which the lines were logged.
  /// It is a broadcast stream, so a line logged while there is no listener
  /// is dropped.
  static Stream<IoLine> get lines => _lines.stream;

  /// Writes one `_BLE_IO` line to [sink] and adds it to [lines].
  static void io(String line) {
    sink(line);
    if (_lines.hasListener) _lines.add(IoLine(DateTime.now(), line));
  }

  static void info(String line) => sink(line);

  static void warn(String line) => sink(line);

  static void debug(String line) => sink(line);

  static String message(String direction, int type, Uint8List bytes) =>
      '$prefix message $direction type=${(type & 0xFF).toRadixString(16).padLeft(2, '0')} len=${bytes.length} hex=${hex(bytes)}';

  static String segment(String direction, int seq, int flags, Uint8List bytes) =>
      '$prefix segment $direction seq=$seq flags=${formatFlags(flags)} len=${bytes.length} hex=${hex(bytes)}';

  /// A request or a response as it is before sealing or after opening: the
  /// encoded `Request` or `Response` of `link.proto`, with any fields of the
  /// application behind it. `SecureLink` logs this line only when
  /// `BlueConnectOptions.logPlaintext` is set.
  static String plain(String direction, Uint8List bytes) => '$prefix plain $direction len=${bytes.length} hex=${hex(bytes)}';

  static String formatFlags(int flags) {
    final parts = <String>[];
    if (flags & SegmentHeader.start != 0) parts.add('start');
    if (flags & SegmentHeader.end != 0) parts.add('end');
    if (flags & SegmentHeader.abort != 0) parts.add('abort');
    return parts.isEmpty ? 'none' : parts.join('+');
  }

  static const _digits = '0123456789ABCDEF';

  /// Uppercase hex with no separators, as `Convert.ToHexString` produces.
  static String hex(List<int> bytes) {
    final out = StringBuffer();
    for (final b in bytes) {
      out.write(_digits[(b >> 4) & 0x0F]);
      out.write(_digits[b & 0x0F]);
    }
    return out.toString();
  }
}
