// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'soak_chart.dart';

/// The samples of a soak run as a CSV file, which the Soak test page shares.
abstract final class SoakCsv {
  /// The first line of the file.
  static const header = 'cycle,started,connect_ms,result';

  /// One line for each sample after [header], for example
  /// `47,2026-12-01T21:06:08.412-08:00,1640.2,passed`. The start time is the
  /// sample's time as it stands, with the offset of its time zone from UTC.
  /// `connect_ms` has one decimal place, and is empty for a cycle that failed
  /// before its connection was made. The result is `passed`,
  /// `connection_failed`, or `command_failed`. Each line ends with a line
  /// feed. No value is formatted for a locale, so the file does not depend on
  /// the phone's region.
  static String write(Iterable<SoakSample> samples) {
    final text = StringBuffer(header)..write('\n');
    for (final sample in samples) {
      text
        ..write(sample.cycle)
        ..write(',')
        ..write(_time(sample.started))
        ..write(',')
        ..write(sample.connectMs?.toStringAsFixed(1) ?? '')
        ..write(',')
        ..write(switch (sample.result) {
          SoakResult.passed => 'passed',
          SoakResult.connectionFailed => 'connection_failed',
          SoakResult.commandFailed => 'command_failed',
        })
        ..write('\n');
    }
    return text.toString();
  }

  /// The name of a file shared from a run that started at [started], for
  /// example `zaffre-soak-20261201-210241.csv`. The CSV file and the image of
  /// one run have the same name apart from [extension].
  static String fileName(DateTime started, String extension) =>
      'zaffre-soak-${_padded(started.year, 4)}${_padded(started.month, 2)}${_padded(started.day, 2)}'
      '-${_padded(started.hour, 2)}${_padded(started.minute, 2)}${_padded(started.second, 2)}.$extension';

  /// A time as the header of the shared image prints it, for example
  /// `2026-12-01 21:02:41`.
  static String dateAndTime(DateTime time) => '${_padded(time.year, 4)}-${_padded(time.month, 2)}-${_padded(time.day, 2)}'
      ' ${_padded(time.hour, 2)}:${_padded(time.minute, 2)}:${_padded(time.second, 2)}';

  static String _time(DateTime time) {
    final offset = time.timeZoneOffset;
    final minutes = offset.inMinutes.abs();
    return '${_padded(time.year, 4)}-${_padded(time.month, 2)}-${_padded(time.day, 2)}'
        'T${_padded(time.hour, 2)}:${_padded(time.minute, 2)}:${_padded(time.second, 2)}.${_padded(time.millisecond, 3)}'
        '${offset.isNegative ? '-' : '+'}${_padded(minutes ~/ 60, 2)}:${_padded(minutes % 60, 2)}';
  }

  static String _padded(int value, int width) => value.toString().padLeft(width, '0');
}
