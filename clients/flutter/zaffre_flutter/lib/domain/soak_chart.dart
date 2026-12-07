// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:math';

/// How one cycle of the soak loop ended.
enum SoakResult {
  /// The connection was made and MCUmgr's os echo returned the text it was
  /// sent.
  passed,

  /// The cycle failed outside the os echo: while it read the registration,
  /// looked the device up, connected, or closed the session.
  connectionFailed,

  /// The connection was made and MCUmgr's os echo failed or returned other
  /// text.
  commandFailed,
}

/// One finished cycle of the soak loop. [cycle] counts from 1. [started] is
/// local time. [connectTime] is null for a cycle that failed before its
/// connection was made.
final class SoakSample {
  const SoakSample(this.cycle, this.started, this.connectTime, this.result);

  final int cycle;
  final DateTime started;
  final Duration? connectTime;
  final SoakResult result;

  /// [connectTime] in milliseconds, with the microseconds as its fraction.
  double? get connectMs => connectTime == null ? null : connectTime!.inMicroseconds / 1000;
}

/// The two graphs of the Soak test page.
enum SoakView {
  /// Connect time against the cycle number, with the failed cycles marked
  /// under it.
  overTheRun,

  /// How many cycles had a connect time in each band of milliseconds.
  distribution,
}

/// One point of the graph of connect time against the cycle number. It is one
/// cycle while the run has no more cycles than the graph has columns. In a
/// longer run it is several cycles in a row, [connectMs] is the longest of
/// their connect times, and [started] is the start of the first of them.
final class SoakColumn {
  const SoakColumn(this.firstCycle, this.lastCycle, this.started, this.connectMs, this.connectionFailures, this.commandFailures);

  final int firstCycle;
  final int lastCycle;
  final DateTime started;
  final double? connectMs;
  final int connectionFailures;
  final int commandFailures;

  @override
  bool operator ==(Object other) =>
      other is SoakColumn &&
      other.firstCycle == firstCycle &&
      other.lastCycle == lastCycle &&
      other.started == started &&
      other.connectMs == connectMs &&
      other.connectionFailures == connectionFailures &&
      other.commandFailures == commandFailures;

  @override
  int get hashCode => Object.hash(firstCycle, lastCycle, started, connectMs, connectionFailures, commandFailures);

  @override
  String toString() => 'SoakColumn($firstCycle, $lastCycle, $started, $connectMs, $connectionFailures, $commandFailures)';
}

/// The connect times of a run counted into bands of [bandWidth] milliseconds.
/// The first band starts at [lowerBound]. [counts] is empty when no cycle of
/// the run has a connect time.
final class SoakHistogram {
  const SoakHistogram(this.lowerBound, this.bandWidth, this.counts);

  final int lowerBound;
  final int bandWidth;
  final List<int> counts;

  /// The count of the band that holds the most cycles, and 0 with no band.
  int get tallest => counts.fold(0, max);

  /// How many cycles have a connect time.
  int get counted => counts.fold(0, (sum, count) => sum + count);
}

/// The arithmetic and the texts of the two graphs of the Soak test page. It
/// has no state and draws nothing. `paintSoakChart` draws from what it
/// returns.
abstract final class SoakChart {
  /// The samples as at most [limit] columns, in cycle order. A run of more
  /// cycles than that is divided into [limit] groups of neighbouring cycles.
  /// A column keeps the longest connect time of its group, because a slow
  /// connection is what the graph is read for, and it keeps the count of each
  /// kind of failure.
  static List<SoakColumn> columns(List<SoakSample> samples, int limit) {
    RangeError.checkValueInInterval(limit, 1, 1 << 31, 'limit');
    final count = samples.length;
    final columns = <SoakColumn>[];
    for (var index = 0; index < count; index++) {
      final sample = samples[index];
      final connectionFailures = sample.result == SoakResult.connectionFailed ? 1 : 0;
      final commandFailures = sample.result == SoakResult.commandFailed ? 1 : 0;
      // columnOf does not decrease and skips no column, so a sample is in the
      // last column of the list or in a new one after it.
      if (columnOf(index, count, limit) == columns.length) {
        columns.add(SoakColumn(sample.cycle, sample.cycle, sample.started, sample.connectMs, connectionFailures, commandFailures));
      } else {
        final current = columns.last;
        columns.last = SoakColumn(
          current.firstCycle,
          sample.cycle,
          current.started,
          _longer(current.connectMs, sample.connectMs),
          current.connectionFailures + connectionFailures,
          current.commandFailures + commandFailures,
        );
      }
    }
    return columns;
  }

  /// The column that holds the sample at [index] of [count] samples.
  static int columnOf(int index, int count, int limit) => count <= limit ? index : index * limit ~/ count;

  /// The gridlines of a vertical axis that reaches [largest]: the distance
  /// between them, from [step], and how many of them are above zero, which is
  /// [most] or fewer. The count varies so that the largest value is in the
  /// top third of the axis or higher. An axis has one gridline above zero
  /// when [largest] is 0.
  static ({int step, int divisions}) axis(double largest, int smallest, [int most = 5]) {
    final distance = step(largest, smallest, most);
    return (step: distance, divisions: max(1, (largest / distance).ceil()));
  }

  /// The gridlines of the histogram's count axis, from [axis]. The count of
  /// the tallest bar is printed above that bar and is [countRoom] high on a
  /// plot [plotHeight] high. The axis is the one for a bar that much taller
  /// than [tallest], so the count is under the top gridline.
  static ({int step, int divisions}) countAxis(int tallest, double plotHeight, double countRoom) =>
      axis(tallest * plotHeight / (plotHeight - countRoom), 1);

  /// The distance between the gridlines of an axis that reaches [largest]
  /// with [divisions] of them above zero or fewer. It is the first value of
  /// [smallest] times 1, 2, 5, 10, 20, 50 and so on that is large enough.
  static int step(double largest, int smallest, [int divisions = 4]) {
    var step = smallest;
    for (var doublings = 0; step * divisions < largest; doublings++) {
      // From a value that starts with 2, the next is 5, which is 2.5 times it.
      step = doublings % 3 == 1 ? step * 5 ~/ 2 : step * 2;
    }
    return step;
  }

  /// The connect times in at most [limit] bands. The band width is the
  /// smallest of 10, 20, 50, 100 ms and so on that covers the shortest and
  /// the longest time in that many bands. A time on the boundary of two bands
  /// is counted in the upper one.
  static SoakHistogram histogram(List<SoakSample> samples, [int limit = 12]) {
    RangeError.checkValueInInterval(limit, 1, 1 << 31, 'limit');
    final times = [
      for (final sample in samples)
        if (sample.connectMs != null) sample.connectMs!,
    ];
    if (times.isEmpty) return const SoakHistogram(0, 0, []);
    final shortest = times.reduce(min);
    final longest = times.reduce(max);
    var width = 10;
    for (var doublings = 0; _band(longest, width) - _band(shortest, width) + 1 > limit; doublings++) {
      width = doublings % 3 == 1 ? width * 5 ~/ 2 : width * 2;
    }
    final first = _band(shortest, width);
    final counts = List.filled(_band(longest, width) - first + 1, 0);
    for (final time in times) {
      counts[_band(time, width) - first]++;
    }
    return SoakHistogram(first * width, width, List.unmodifiable(counts));
  }

  /// The unbroken runs of columns that have a connect time, each as its first
  /// column and the column after its last. The line of the graph has one
  /// piece for each run, so it has a gap at a column with no connect time.
  static List<({int from, int to})> runs(List<SoakColumn> columns) {
    final runs = <({int from, int to})>[];
    int? from;
    for (var column = 0; column <= columns.length; column++) {
      final connected = column < columns.length && columns[column].connectMs != null;
      if (connected) {
        from ??= column;
      } else if (from != null) {
        runs.add((from: from, to: column));
        from = null;
      }
    }
    return runs;
  }

  /// The cycle numbers printed under the graph of [count] cycles: cycle 1,
  /// and up to five round numbers after it. Cycle 1 is left out when its
  /// column is closer than 24 units to the column of the first round number,
  /// on a plot [plotWidth] wide with at most [limit] columns.
  static List<int> cycleLabels(int count, int limit, double plotWidth) {
    if (count == 0) return const [];
    final columns = min(count, limit);
    double x(int cycle) => (columnOf(cycle - 1, count, limit) + 0.5) * plotWidth / columns;
    final distance = step(count.toDouble(), 1, 5);
    return [
      if (distance > 1 && (distance > count || x(distance) - x(1) >= 24)) 1,
      for (var cycle = distance; cycle <= count; cycle += distance) cycle,
    ];
  }

  /// The line under the card's title for the graph of connect time against
  /// the cycle number, of [count] cycles in at most [limit] columns.
  static String runCaption(int count, int limit) => count <= limit
      ? 'Milliseconds, for each cycle of the run'
      : 'Milliseconds, each point the slowest of up to ${(count + limit - 1) ~/ limit} cycles';

  /// The line under the card's title for the histogram.
  static String distributionCaption(SoakHistogram histogram) => histogram.counts.isEmpty
      ? 'Number of cycles in each band of connect time'
      : 'Number of cycles in each ${histogram.bandWidth} ms band';

  /// The line under the histogram of a run of [count] cycles, which says how
  /// many of them the histogram counts. It is null when it counts them all.
  static String? distributionNote(SoakHistogram histogram, int count) => histogram.counted == count
      ? null
      : '${grouped(histogram.counted)} of ${_counted(count, 'cycle')}. A cycle that failed before it connected has no connect time.';

  /// The run in one sentence, for example "80 cycles, connect time 601 to
  /// 1,640 ms, 2 connection failures, 1 command failure". It is the
  /// accessible label of the page's graph and a line of the shared image.
  static String summary(List<SoakSample> samples) {
    var connectionFailures = 0;
    var commandFailures = 0;
    double? shortest;
    double? longest;
    for (final sample in samples) {
      if (sample.result == SoakResult.connectionFailed) connectionFailures++;
      if (sample.result == SoakResult.commandFailed) commandFailures++;
      final time = sample.connectMs;
      if (time != null) {
        shortest = shortest == null ? time : min(shortest, time);
        longest = longest == null ? time : max(longest, time);
      }
    }
    final times = shortest == null ? 'no connect time' : 'connect time ${milliseconds(shortest)} to ${milliseconds(longest!)} ms';
    return '${_counted(samples.length, 'cycle')}, $times, ${_counted(connectionFailures, 'connection failure')}, ${_counted(commandFailures, 'command failure')}';
  }

  /// The two lines of the box beside a selected column. The first is the
  /// cycle and its start time, or the range of cycles of a merged column. The
  /// second is the connect time and the failures.
  static ({String first, String second}) callout(SoakColumn column) {
    final single = column.firstCycle == column.lastCycle;
    final failures = column.connectionFailures + column.commandFailures;
    final time = column.connectMs;
    return (
      first: single
          ? 'Cycle ${grouped(column.firstCycle)} at ${_two(column.started.hour)}:${_two(column.started.minute)}:${_two(column.started.second)}'
          : 'Cycles ${grouped(column.firstCycle)} to ${grouped(column.lastCycle)}',
      second: [
        if (time != null) '${single ? '' : 'slowest '}${milliseconds(time)} ms',
        if (single && column.connectionFailures > 0) 'connection failed',
        if (single && column.commandFailures > 0) 'command failed',
        if (!single && failures > 0) '${grouped(failures)} failed',
      ].join(', '),
    );
  }

  /// A time in whole milliseconds, with a comma between each group of three
  /// digits.
  static String milliseconds(double time) => grouped(time.round());

  /// [value] with a comma between each group of three digits, whatever the
  /// phone's region.
  static String grouped(int value) {
    final digits = value.toString();
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }

  static String _counted(int count, String noun) => '${grouped(count)} $noun${count == 1 ? '' : 's'}';

  static String _two(int value) => value.toString().padLeft(2, '0');

  static int _band(double milliseconds, int width) => milliseconds ~/ width;

  static double? _longer(double? a, double? b) => a == null ? b : (b == null ? a : max(a, b));
}
