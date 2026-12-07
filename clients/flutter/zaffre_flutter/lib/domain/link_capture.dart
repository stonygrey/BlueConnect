// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import '../data/link_log_settings.dart';

/// The link log: the most recent `_BLE_IO` lines of the stream it is given,
/// kept in memory while the switch is on. The lines are those of every
/// session, with any device. Each line is kept as the text of one line of a
/// log file: the time, a space, the line, and a line feed. `zaffre trace`
/// reads a file of such lines.
///
/// The capacity is a byte count of that text, so the text that [export]
/// returns is never longer than the capacity. A line that would take the
/// total over the capacity is added after the oldest lines are dropped, whole,
/// until it fits.
///
/// It writes no file, and what it holds is gone when the app ends. The switch
/// and the capacity are stored in [LinkLogSettings] when they change, and
/// [load] reads them. With nothing stored, the switch is on and the capacity
/// is [defaultCapacity].
final class LinkCapture extends ChangeNotifier {
  /// [options] is the value that each object which creates a session (e.g.
  /// `DeviceSession` and `CommandRunner`) reads when it creates one.
  /// [setEnabled] replaces it with a copy that has
  /// [BlueConnectOptions.logPlaintext] set to the switch, which is how the
  /// flag reaches the next session. A session that is open keeps the setting
  /// it was created with.
  ///
  /// The capture is on from here, so an app that creates it before it opens a
  /// session has the plaintext of its first session.
  LinkCapture(this._source, this._options, this._settings) {
    _apply(true);
  }

  static const megabyte = 1024 * 1024;
  static const defaultCapacity = 8 * megabyte;

  /// The capacities the Size menu offers, in bytes.
  static const capacities = [2 * megabyte, 4 * megabyte, 8 * megabyte, 16 * megabyte, 32 * megabyte];

  final Stream<IoLine> _source;
  final ValueNotifier<BlueConnectOptions> _options;
  final LinkLogSettings _settings;

  /// One list for each line, oldest first.
  final _lines = ListQueue<Uint8List>();

  /// The subscription to the stream of lines, which is null while the switch
  /// is off.
  StreamSubscription<IoLine>? _listening;
  bool _enabled = false;
  int _capacity = defaultCapacity;
  int _used = 0;

  bool get isEnabled => _enabled;

  /// The most text the log keeps, in bytes.
  int get capacity => _capacity;

  /// The length of the text the log holds, in bytes.
  int get used => _used;

  int get lineCount => _lines.length;

  /// Applies the stored switch and capacity. A stored capacity that is not
  /// one of [capacities] is not applied.
  Future<void> load() async {
    final enabled = await _settings.enabled();
    final capacity = await _settings.capacity();
    if (capacity != null && capacities.contains(capacity)) {
      _capacity = capacity;
      _dropUntil(capacity);
    }
    if (enabled != null && enabled != _enabled) _apply(enabled);
    notifyListeners();
  }

  /// Turns the switch on or off. Turning it off keeps the lines the log
  /// holds, and adds no more.
  Future<void> setEnabled(bool enabled) async {
    if (enabled == _enabled) return;
    _apply(enabled);
    notifyListeners();
    await _settings.setEnabled(enabled);
  }

  /// Sets the capacity to one of [capacities]. A smaller capacity drops the
  /// oldest lines until the rest fit.
  Future<void> setCapacity(int capacity) async {
    if (!capacities.contains(capacity)) {
      throw ArgumentError.value(capacity, 'capacity', 'The capacity is 2, 4, 8, 16 or 32 MB.');
    }
    _capacity = capacity;
    _dropUntil(capacity);
    notifyListeners();
    await _settings.setCapacity(capacity);
  }

  void clear() {
    _lines.clear();
    _used = 0;
    notifyListeners();
  }

  /// The text of the lines the log holds, oldest first. It is empty when the
  /// log holds none.
  Uint8List export() {
    final text = Uint8List(_used);
    var at = 0;
    for (final line in _lines) {
      text.setRange(at, at + line.length, line);
      at += line.length;
    }
    return text;
  }

  /// The usage line of the card, e.g. "1.2 MB of 8 MB used, 7,412 lines". The
  /// amount held is in kilobytes below 1 MB, and in megabytes with one
  /// decimal place from there.
  String get usageText {
    final held = _used < megabyte ? '${_grouped((_used / 1024).round())} KB' : '${(_used / megabyte).toStringAsFixed(1)} MB';
    return '$held of ${capacityText(_capacity)} used, ${_grouped(lineCount)} ${lineCount == 1 ? 'line' : 'lines'}';
  }

  /// A capacity as the Size menu shows it, e.g. "8 MB".
  static String capacityText(int capacity) => '${capacity ~/ megabyte} MB';

  /// The time in front of an exported line, e.g.
  /// `2026-11-30T17:02:11.1081230-08:00`: the date and time of [time] as it
  /// stands, seven decimal places of the second, and the offset of its time
  /// zone from UTC. `zaffre trace` reads a time in this form only. A
  /// [DateTime] counts microseconds, so the seventh place is always 0.
  static String timeText(DateTime time) {
    final offset = time.timeZoneOffset;
    final minutes = offset.inMinutes.abs();
    final fraction = _padded(time.millisecond * 1000 + time.microsecond, 6);
    return '${_padded(time.year, 4)}-${_padded(time.month, 2)}-${_padded(time.day, 2)}'
        'T${_padded(time.hour, 2)}:${_padded(time.minute, 2)}:${_padded(time.second, 2)}.${fraction}0'
        '${offset.isNegative ? '-' : '+'}${_padded(minutes ~/ 60, 2)}:${_padded(minutes % 60, 2)}';
  }

  /// The name of an export made at [time], e.g.
  /// `zaffre-link-20261130-170211.log`.
  static String fileName(DateTime time) => 'zaffre-link-${_padded(time.year, 4)}${_padded(time.month, 2)}${_padded(time.day, 2)}'
      '-${_padded(time.hour, 2)}${_padded(time.minute, 2)}${_padded(time.second, 2)}.log';

  @override
  void dispose() {
    _enabled = false;
    unawaited(_listening?.cancel());
    _listening = null;
    super.dispose();
  }

  void _take(IoLine line) {
    final text = utf8.encode('${timeText(line.time)} ${line.text}\n');
    // A line longer than the capacity is not kept, because the export would
    // then be longer than the capacity.
    if (text.length > _capacity) return;
    _dropUntil(_capacity - text.length);
    _lines.add(text);
    _used += text.length;
    notifyListeners();
  }

  /// Sets the plaintext flag, and listens to the stream of lines or cancels
  /// the subscription. A line that was logged before the switch was turned
  /// off, and that the stream had not yet delivered, is not kept.
  void _apply(bool enabled) {
    _enabled = enabled;
    _options.value = _options.value.withLogPlaintext(enabled);
    if (enabled) {
      _listening = _source.listen(_take);
    } else {
      unawaited(_listening?.cancel());
      _listening = null;
    }
  }

  /// Drops the oldest lines until no more than [limit] bytes are held.
  void _dropUntil(int limit) {
    while (_used > limit) {
      _used -= _lines.removeFirst().length;
    }
  }

  static String _padded(int value, int width) => value.toString().padLeft(width, '0');

  /// [value] with a comma between each group of three digits.
  static String _grouped(int value) {
    final digits = value.toString();
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }
}
