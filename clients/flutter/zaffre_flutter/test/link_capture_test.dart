// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zaffre_flutter/data/credential_store.dart';
import 'package:zaffre_flutter/data/link_log_settings.dart';
import 'package:zaffre_flutter/domain/link_capture.dart';

final class MemorySettings implements LinkLogSettings {
  bool? storedEnabled;
  int? storedCapacity;

  @override
  Future<bool?> enabled() async => storedEnabled;

  @override
  Future<void> setEnabled(bool enabled) async => storedEnabled = enabled;

  @override
  Future<int?> capacity() async => storedCapacity;

  @override
  Future<void> setCapacity(int capacity) async => storedCapacity = capacity;
}

final class MemoryStore implements CredentialStore {
  final values = <String, Uint8List>{};

  @override
  Future<Uint8List?> get(String key) async => values[key];

  @override
  Future<void> set(String key, Uint8List? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

/// One line of an export, split at the places `zaffre trace` splits it.
final class Exported {
  Exported(this.time, this.text, this.bytes);

  final String time;
  final String text;
  final Uint8List bytes;

  /// The number in the first four bytes of a numbered line.
  int get number => ByteData.sublistView(bytes).getUint32(0, Endian.little);
}

/// [LinkCapture], fed through a stream as `IoLog.lines` feeds it. A numbered
/// line is a `message` line whose frame starts with its number in four bytes,
/// so that a test can read from the export which lines were kept.
void main() {
  const megabyte = 1024 * 1024;

  /// The frame length of a numbered line in the capacity tests. Its line is
  /// 4,078 bytes of text.
  const longFrame = 2000;
  final timePattern = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}[+-]\d{2}:\d{2}$');
  final linePattern =
      RegExp(r'^_BLE_IO (message|segment|plain) (read|write)( type=[0-9a-f]{2})?( seq=\d+)?( flags=[a-z+]+)? len=(\d+) hex=([0-9A-F]*)$');

  late StreamController<IoLine> feed;
  late ValueNotifier<BlueConnectOptions> options;
  late MemorySettings settings;
  late LinkCapture capture;

  setUp(() {
    feed = StreamController<IoLine>.broadcast();
    options = ValueNotifier(const BlueConnectOptions());
    settings = MemorySettings();
    capture = LinkCapture(feed.stream, options, settings);
  });

  tearDown(() async {
    capture.dispose();
    await feed.close();
  });

  Future<void> log(String text, {DateTime? time}) async {
    feed.add(IoLine(time ?? DateTime.now(), text));
    await pumpEventQueue(times: 2);
  }

  Uint8List numbered(int number, int frameLength) {
    final frame = Uint8List(frameLength);
    ByteData.sublistView(frame).setUint32(0, number, Endian.little);
    return frame;
  }

  Future<void> logNumbered(int number, [int frameLength = 4]) => log(IoLog.message('write', 0x02, numbered(number, frameLength)));

  /// Adds the numbered lines from [first] to [last] and waits once for the
  /// stream to deliver them all.
  Future<void> logNumberedRange(int first, int last, int frameLength) async {
    for (var number = first; number <= last; number++) {
      feed.add(IoLine(DateTime.now(), IoLog.message('write', 0x02, numbered(number, frameLength))));
    }
    await pumpEventQueue(times: 2);
  }

  /// The export, as one parsed line for each line of text. A line that does
  /// not have the format fails the test.
  List<Exported> exported() {
    final text = utf8.decode(capture.export());
    if (text.isEmpty) return [];
    expect(text, endsWith('\n'));
    return [
      for (final line in text.substring(0, text.length - 1).split('\n'))
        () {
          final space = line.indexOf(' ');
          final time = line.substring(0, space);
          final rest = line.substring(space + 1);
          expect(time, matches(timePattern));
          final match = linePattern.firstMatch(rest);
          expect(match, isNotNull, reason: rest);
          final hex = match!.group(7)!;
          expect(hex.length, int.parse(match.group(6)!) * 2);
          return Exported(time, rest, Uint8List.fromList([for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]));
        }(),
    ];
  }

  List<int> exportedNumbers() => [for (final line in exported()) line.number];

  test('the switch is on and the capacity is 8 MB until they are set', () async {
    expect(capture.isEnabled, isTrue);
    expect(capture.capacity, 8 * megabyte);
    expect(capture.used, 0);
    expect(capture.lineCount, 0);
    expect(options.value.logPlaintext, isTrue);

    await logNumbered(1);

    expect(exportedNumbers(), [1]);
  });

  test('nothing is kept while the switch is off', () async {
    await capture.setEnabled(false);
    expect(options.value.logPlaintext, isFalse);
    expect(feed.hasListener, isFalse);

    await logNumbered(1);
    await logNumbered(2);

    expect(capture.isEnabled, isFalse);
    expect(capture.used, 0);
    expect(capture.lineCount, 0);
    expect(capture.export(), isEmpty);
  });

  test('lines are kept in order while the switch is on', () async {
    for (var number = 1; number <= 5; number++) {
      await logNumbered(number);
    }

    expect(exportedNumbers(), [1, 2, 3, 4, 5]);
    expect(capture.lineCount, 5);
    expect(capture.used, capture.export().length);
  });

  test('turning the switch off keeps the lines and adds no more', () async {
    await logNumbered(1);
    await capture.setEnabled(false);
    await logNumbered(2);

    expect(exportedNumbers(), [1]);
    expect(capture.isEnabled, isFalse);
    expect(options.value.logPlaintext, isFalse);

    await capture.setEnabled(true);
    expect(options.value.logPlaintext, isTrue);
    await logNumbered(3);

    expect(exportedNumbers(), [1, 3]);
  });

  test('a line the stream had not delivered when the switch was turned off is not kept', () async {
    feed.add(IoLine(DateTime.now(), IoLog.message('write', 0x02, numbered(1, 4))));
    await capture.setEnabled(false);
    await pumpEventQueue(times: 2);

    expect(capture.export(), isEmpty);
  });

  test('the oldest whole lines are dropped at capacity and the total never exceeds it', () async {
    const capacity = 2 * megabyte;
    const count = 700;
    var largest = 0;
    capture.addListener(() => largest = capture.used > largest ? capture.used : largest);
    await capture.setCapacity(capacity);

    await logNumberedRange(1, count, longFrame);

    // Every line is the same length, so the lines kept are the newest ones
    // that fit, and one more would not.
    final text = capture.export();
    final lineLength = text.length ~/ capture.lineCount;
    final kept = capacity ~/ lineLength;
    expect(kept, lessThan(count));
    expect(exportedNumbers(), [for (var number = count - kept + 1; number <= count; number++) number]);
    expect(text.length, kept * lineLength);
    expect(capture.used, text.length);
    expect(largest, inInclusiveRange(capacity - lineLength + 1, capacity));
  });

  test('a smaller capacity drops the oldest lines and a larger one drops none', () async {
    const smaller = 2 * megabyte;
    const count = 700;
    await logNumberedRange(1, count, longFrame);

    expect(capture.lineCount, count);
    final lineLength = capture.used ~/ count;

    await capture.setCapacity(smaller);

    final kept = smaller ~/ lineLength;
    expect(capture.capacity, smaller);
    expect(capture.used, kept * lineLength);
    expect(capture.lineCount, kept);
    expect(exportedNumbers(), [for (var number = count - kept + 1; number <= count; number++) number]);

    await capture.setCapacity(32 * megabyte);

    expect(capture.capacity, 32 * megabyte);
    expect(capture.used, kept * lineLength);
    expect(capture.lineCount, kept);
  });

  test('a line longer than the capacity is not kept', () async {
    await capture.setCapacity(2 * megabyte);
    await logNumbered(1);
    await logNumbered(2, megabyte + 1);

    expect(exportedNumbers(), [1]);
  });

  test('each of the five capacities is taken and any other is refused', () async {
    expect(LinkCapture.capacities, [2 * megabyte, 4 * megabyte, 8 * megabyte, 16 * megabyte, 32 * megabyte]);
    for (final capacity in LinkCapture.capacities) {
      await capture.setCapacity(capacity);
      expect(capture.capacity, capacity);
    }

    await expectLater(capture.setCapacity(megabyte), throwsArgumentError);
    await expectLater(capture.setCapacity(6 * megabyte), throwsArgumentError);
    expect(capture.capacity, 32 * megabyte);
    expect(settings.storedCapacity, 32 * megabyte);
  });

  test('clear empties it', () async {
    await logNumbered(1);
    await logNumbered(2);

    capture.clear();

    expect(capture.isEnabled, isTrue);
    expect(capture.used, 0);
    expect(capture.lineCount, 0);
    expect(capture.export(), isEmpty);

    await logNumbered(3);

    expect(exportedNumbers(), [3]);
  });

  test('an exported line is the time, a space, the line, and a line feed', () async {
    final time = DateTime.utc(2026, 11, 30, 17, 2, 11, 108, 123);
    await log(IoLog.plain('write', Uint8List.fromList([0x08, 0x01])), time: time);

    expect(utf8.decode(capture.export()), '2026-11-30T17:02:11.1081230+00:00 _BLE_IO plain write len=2 hex=0801\n');
  });

  test('every kind of line is exported with its time and its text', () async {
    final lines = [
      IoLog.plain('write', Uint8List.fromList([0x08, 0x01])),
      IoLog.message('write', 0x02, Uint8List.fromList([0x02, 0xAA, 0xBB])),
      IoLog.segment('write', 3, SegmentHeader.start | SegmentHeader.end, Uint8List.fromList([0x33, 0x02, 0xAA, 0xBB])),
      IoLog.segment('read', 4, SegmentHeader.start, Uint8List.fromList([0x41, 0x02])),
    ];
    final times = [for (var i = 0; i < lines.length; i++) DateTime(2026, 12, 1, 9, 5, 7, 40 + i, 6)];
    for (var i = 0; i < lines.length; i++) {
      await log(lines[i], time: times[i]);
    }

    final kept = exported();
    expect([for (final line in kept) line.text], lines);
    expect([for (final line in kept) line.time], [for (final time in times) LinkCapture.timeText(time)]);
    // The time has the offset of the time zone, so it names the instant.
    expect([for (final line in kept) DateTime.parse(line.time)], [for (final time in times) time.toUtc()]);
  });

  test('the time has seven decimal places and the offset of the time zone', () {
    expect(LinkCapture.timeText(DateTime.utc(2026, 1, 2, 3, 4, 5)), '2026-01-02T03:04:05.0000000+00:00');
    expect(LinkCapture.timeText(DateTime.utc(2026, 11, 30, 17, 2, 11, 108, 123)), '2026-11-30T17:02:11.1081230+00:00');

    final local = DateTime(2026, 11, 30, 17, 2, 11, 5, 40);
    final offset = local.timeZoneOffset;
    final minutes = offset.inMinutes.abs();
    final suffix = '${offset.isNegative ? '-' : '+'}${'${minutes ~/ 60}'.padLeft(2, '0')}:${'${minutes % 60}'.padLeft(2, '0')}';
    expect(LinkCapture.timeText(local), '2026-11-30T17:02:11.0050400$suffix');
  });

  test('the file name has the date and the time of the export', () {
    expect(LinkCapture.fileName(DateTime(2026, 11, 30, 17, 2, 11)), 'zaffre-link-20261130-170211.log');
    expect(LinkCapture.fileName(DateTime(2026, 1, 2, 3, 4, 5)), 'zaffre-link-20260102-030405.log');
  });

  test('the usage line has the text held, the capacity, and the line count', () async {
    expect(capture.usageText, '0 KB of 8 MB used, 0 lines');

    await logNumbered(1);
    expect(capture.usageText, '0 KB of 8 MB used, 1 line');

    // 200 lines of 4,078 bytes are 815,600 bytes, and 300 are 1,223,400.
    capture.clear();
    await logNumberedRange(1, 200, longFrame);
    expect(capture.usageText, '796 KB of 8 MB used, 200 lines');
    await logNumberedRange(201, 300, longFrame);
    expect(capture.usageText, '1.2 MB of 8 MB used, 300 lines');

    await capture.setCapacity(32 * megabyte);
    await logNumberedRange(301, 1500, longFrame);
    expect(capture.usageText, '5.8 MB of 32 MB used, 1,500 lines');
  });

  test('the switch and the capacity are stored when they change', () async {
    expect(settings.storedEnabled, isNull);
    expect(settings.storedCapacity, isNull);

    await capture.setEnabled(false);
    await capture.setCapacity(16 * megabyte);

    expect(settings.storedEnabled, isFalse);
    expect(settings.storedCapacity, 16 * megabyte);
  });

  test('load applies the stored switch and capacity', () async {
    settings
      ..storedEnabled = false
      ..storedCapacity = 4 * megabyte;
    var notified = 0;
    capture.addListener(() => notified++);

    await capture.load();

    expect(capture.isEnabled, isFalse);
    expect(capture.capacity, 4 * megabyte);
    expect(options.value.logPlaintext, isFalse);
    expect(notified, 1);
    await logNumbered(1);
    expect(capture.export(), isEmpty);
  });

  test('load with nothing stored leaves the switch on and the capacity at 8 MB', () async {
    await capture.load();

    expect(capture.isEnabled, isTrue);
    expect(capture.capacity, 8 * megabyte);
    expect(options.value.logPlaintext, isTrue);
  });

  test('load does not apply a stored capacity that is not one of the five', () async {
    settings.storedCapacity = 6 * megabyte;

    await capture.load();

    expect(capture.capacity, 8 * megabyte);
  });

  test('the stored settings are text in the credential store', () async {
    final store = MemoryStore();
    final stored = StoredLinkLogSettings(store);
    expect(await stored.enabled(), isNull);
    expect(await stored.capacity(), isNull);

    await stored.setEnabled(false);
    await stored.setCapacity(16 * megabyte);

    expect(utf8.decode(store.values['zaffre.linklog.enabled']!), 'false');
    expect(utf8.decode(store.values['zaffre.linklog.capacity']!), '16777216');
    expect(await StoredLinkLogSettings(store).enabled(), isFalse);
    expect(await StoredLinkLogSettings(store).capacity(), 16 * megabyte);

    await stored.setEnabled(true);
    expect(await stored.enabled(), isTrue);
  });

  test('the options keep their other values when the flag is set', () async {
    final custom = ValueNotifier(const BlueConnectOptions(commandTimeout: Duration(seconds: 3)));
    final other = LinkCapture(feed.stream, custom, MemorySettings());
    expect(custom.value.logPlaintext, isTrue);
    expect(custom.value.commandTimeout, const Duration(seconds: 3));
    await other.setEnabled(false);
    expect(custom.value.logPlaintext, isFalse);
    expect(custom.value.commandTimeout, const Duration(seconds: 3));
    other.dispose();
  });
}
