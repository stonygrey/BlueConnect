// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pipes.dart';

/// The `plain` line and the stream of [IoLog.lines]. The lines of a session
/// need Torann, so `loopback_test.dart` of the app reads them on a device.
void main() {
  final sunk = <String>[];
  setUp(() {
    sunk.clear();
    IoLog.sink = sunk.add;
  });

  test('the plain line has the direction, the length, and uppercase hex', () {
    expect(IoLog.plain('write', Uint8List.fromList([0x08, 0x01, 0xAB])), '_BLE_IO plain write len=3 hex=0801AB');
    expect(IoLog.plain('read', Uint8List(0)), '_BLE_IO plain read len=0 hex=');
  });

  test('logPlaintext is on until it is cleared', () {
    const options = BlueConnectOptions(commandTimeout: Duration(seconds: 3));
    expect(options.logPlaintext, isTrue);
    final off = options.withLogPlaintext(false);
    expect(off.logPlaintext, isFalse);
    expect(off.commandTimeout, const Duration(seconds: 3));
    expect(off.serviceUuid, options.serviceUuid);
    expect(off.withLogPlaintext(true).logPlaintext, isTrue);
  });

  test('a line logged with io goes to the sink and to every listener, with its time', () async {
    final first = <IoLine>[];
    final second = <IoLine>[];
    final firstListener = IoLog.lines.listen(first.add);
    final secondListener = IoLog.lines.listen(second.add);
    final before = DateTime.now();
    IoLog.io(IoLog.plain('write', Uint8List.fromList([1])));
    IoLog.io(IoLog.message('write', 0x02, Uint8List.fromList([2, 3])));
    final after = DateTime.now();
    await pumpEventQueue();

    final texts = ['_BLE_IO plain write len=1 hex=01', '_BLE_IO message write type=02 len=2 hex=0203'];
    expect(sunk, texts);
    expect(first.map((line) => line.text), texts);
    expect(second.map((line) => line.text), texts);
    for (final line in first) {
      expect(line.time.isUtc, isFalse);
      expect(line.time.isBefore(before), isFalse);
      expect(line.time.isAfter(after), isFalse);
    }

    // A listener that was cancelled is given no more lines.
    await firstListener.cancel();
    IoLog.io(IoLog.plain('read', Uint8List.fromList([4])));
    await pumpEventQueue();
    expect(first, hasLength(2));
    expect(second, hasLength(3));
    await secondListener.cancel();
  });

  test('a line that is not an io line goes to the sink only', () async {
    final lines = <IoLine>[];
    final listener = IoLog.lines.listen(lines.add);
    IoLog.info('Secure link established.');
    IoLog.warn('Connect attempt 1 failed.');
    IoLog.debug('Ignoring frame type 3.');
    await pumpEventQueue();
    expect(sunk, hasLength(3));
    expect(lines, isEmpty);
    await listener.cancel();
  });

  test('a segment link logs each segment it writes and reads to the stream', () async {
    final lines = <IoLine>[];
    final listener = IoLog.lines.listen(lines.add);
    final (a, b) = LoopbackPipe.pair(mtu: 20);
    final receive = SegmentLink(b, 2304).read();
    await SegmentLink(a, 2304).write(payload(30));
    expect(await receive, payload(30));
    await pumpEventQueue();

    final texts = lines.map((line) => line.text).toList();
    expect(texts.where((text) => text.startsWith('_BLE_IO segment write ')), hasLength(2));
    expect(texts.where((text) => text.startsWith('_BLE_IO segment read ')), hasLength(2));
    expect(texts, everyElement(matches(RegExp(r'^_BLE_IO segment (read|write) seq=\d+ flags=[a-z+]+ len=\d+ hex=[0-9A-F]+$'))));
    await listener.cancel();
  });
}
