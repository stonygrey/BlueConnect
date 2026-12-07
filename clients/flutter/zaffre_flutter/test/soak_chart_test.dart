// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';
import 'package:zaffre_flutter/domain/soak_chart.dart';
import 'package:zaffre_flutter/domain/soak_csv.dart';

/// Cycle 1 of every run starts at 21:02:41 local time on 2026-12-01, and each
/// later cycle 4 seconds after the one before it.
final start = DateTime(2026, 12, 1, 21, 2, 41);

Duration? duration(double? milliseconds) => milliseconds == null ? null : Duration(microseconds: (milliseconds * 1000).round());

/// A sample for each argument: a connect time in milliseconds, or null for a
/// cycle whose connection failed. [commandFailed] lists the cycles, from 1,
/// whose command failed.
List<SoakSample> run(List<double?> milliseconds, {Set<int> commandFailed = const {}}) => [
      for (final (index, time) in milliseconds.indexed)
        SoakSample(
          index + 1,
          start.add(Duration(seconds: 4 * index)),
          duration(time),
          commandFailed.contains(index + 1) ? SoakResult.commandFailed : (time == null ? SoakResult.connectionFailed : SoakResult.passed),
        ),
    ];

void main() {
  group('columns', () {
    test('a short run has one column for each cycle', () {
      final columns = SoakChart.columns(run([700, null, 820]), 10);

      expect(columns, hasLength(3));
      expect(columns[0], SoakColumn(1, 1, start, 700, 0, 0));
      expect(columns[1], SoakColumn(2, 2, start.add(const Duration(seconds: 4)), null, 1, 0));
      expect(columns[2].firstCycle, 3);
    });

    test('a long run is merged, and a column keeps its slowest cycle and its failures', () {
      final columns = SoakChart.columns(run([700, 900, null, 650, 610, 1640], commandFailed: {5}), 3);

      expect(columns, [
        SoakColumn(1, 2, start, 900, 0, 0),
        SoakColumn(3, 4, start.add(const Duration(seconds: 8)), 650, 1, 0),
        SoakColumn(5, 6, start.add(const Duration(seconds: 16)), 1640, 0, 1),
      ]);
    });

    test('a column of cycles that all failed to connect has no connect time', () {
      final columns = SoakChart.columns(run([null, null, 700, 710]), 2);

      expect(columns[0].connectMs, isNull);
      expect(columns[0].connectionFailures, 2);
    });

    test('the column of sample i of n is i times the limit over n', () {
      expect(SoakChart.columnOf(5, 10, 136), 5);
      expect(SoakChart.columnOf(0, 300, 136), 0);
      expect(SoakChart.columnOf(150, 300, 136), 68);
      expect(SoakChart.columnOf(299, 300, 136), 135);
    });

    test('a limit under 1 is refused', () {
      expect(() => SoakChart.columns(run([700]), 0), throwsRangeError);
    });

    test('the line has a piece for each unbroken run of columns with a connect time', () {
      final columns = SoakChart.columns(run([500, 1000, null, 2000]), 10);

      expect(SoakChart.runs(columns), [(from: 0, to: 2), (from: 3, to: 4)]);
      expect(SoakChart.runs(SoakChart.columns(run([null, null]), 10)), isEmpty);
      expect(SoakChart.runs(const []), isEmpty);
    });
  });

  group('axis', () {
    test('the step is the first of 50, 100, 250, 500 that reaches the largest value in four steps', () {
      const cases = {0: 50, 200: 50, 201: 100, 756: 250, 1640: 500, 2001: 1000, 30000: 10000};
      for (final MapEntry(key: longest, value: step) in cases.entries) {
        expect(SoakChart.step(longest.toDouble(), 50), step, reason: '$longest');
      }
    });

    test('the time axis has five gridlines or fewer and the longest time in its top third', () {
      const cases = {0: (10, 1), 80: (20, 4), 3561: (1000, 4), 4141: (1000, 5), 5001: (2000, 3), 30000: (10000, 3)};
      for (final MapEntry(key: longest, value: (step, divisions)) in cases.entries) {
        expect(SoakChart.axis(longest.toDouble(), 10), (step: step, divisions: divisions), reason: '$longest');
      }
    });

    test('the count axis has five gridlines or fewer, and its top is 18 of 140 pixels or more above the tallest bar', () {
      const cases = {0: (1, 1), 1: (1, 2), 4: (1, 5), 9: (5, 3), 95: (50, 3), 143: (50, 4), 150: (50, 4), 1200: (500, 3)};
      for (final MapEntry(key: tallest, value: (step, divisions)) in cases.entries) {
        expect(SoakChart.countAxis(tallest, 140, 18), (step: step, divisions: divisions), reason: '$tallest');
        expect(tallest * 140 / (step * divisions), lessThanOrEqualTo(140 - 18), reason: '$tallest');
      }
    });

    test('the count step is the first of 1, 2, 5, 10 that reaches the tallest bar in four steps', () {
      const cases = {4: 1, 5: 2, 37: 10, 41: 20};
      for (final MapEntry(key: tallest, value: step) in cases.entries) {
        expect(SoakChart.step(tallest.toDouble(), 1), step, reason: '$tallest');
      }
    });

    test('cycle 1 and up to five round numbers are labelled', () {
      expect(SoakChart.cycleLabels(0, 136, 272), isEmpty);
      expect(SoakChart.cycleLabels(4, 136, 272), [1, 2, 3, 4]);
      // The columns of cycles 1 and 2 of 8 are 34 apart on a plot 272 wide.
      expect(SoakChart.cycleLabels(8, 136, 272), [1, 2, 4, 6, 8]);
      // The columns of cycles 1 and 10 of 40 are 61 apart.
      expect(SoakChart.cycleLabels(40, 136, 272), [1, 10, 20, 30, 40]);
      expect(SoakChart.cycleLabels(12, 136, 272), [1, 5, 10]);
      expect(SoakChart.cycleLabels(1200, 136, 272), [1, 500, 1000]);
    });

    test('cycle 1 is not labelled when it is closer than 24 units to the first round number', () {
      // The columns of cycles 1 and 2 of 6 are 16.7 apart on a plot 100 wide,
      // and 45.3 apart on a plot 272 wide.
      expect(SoakChart.cycleLabels(6, 136, 100), [2, 4, 6]);
      expect(SoakChart.cycleLabels(6, 136, 272), [1, 2, 4, 6]);
    });
  });

  group('histogram', () {
    test('each connect time is counted into its band, and a time on a boundary into the upper band', () {
      final histogram = SoakChart.histogram(run([601, 650, 699.9, 700, 812, null, 1640]));

      expect(histogram.lowerBound, 600);
      expect(histogram.bandWidth, 100);
      expect(histogram.counts, [3, 1, 1, 0, 0, 0, 0, 0, 0, 0, 1]);
      expect(histogram.tallest, 3);
      expect(histogram.counted, 6);
    });

    test('times that are close together have narrow bands', () {
      final histogram = SoakChart.histogram(run([601, 615, 688]));

      expect(histogram.lowerBound, 600);
      expect(histogram.bandWidth, 10);
      expect(histogram.counts, hasLength(9));
    });

    test('a run with no connect time has no band', () {
      final histogram = SoakChart.histogram(run([null, null]));

      expect(histogram.counts, isEmpty);
      expect(histogram.tallest, 0);
    });
  });

  group('texts', () {
    test('the summary counts the cycles, the range of connect times, and each kind of failure', () {
      expect(SoakChart.summary(run([500, 1000, null, 2000])), '4 cycles, connect time 500 to 2,000 ms, 1 connection failure, 0 command failures');
      expect(SoakChart.summary(run([601, null, 1640.2, null, 700], commandFailed: {5})), '5 cycles, connect time 601 to 1,640 ms, 2 connection failures, 1 command failure');
      expect(SoakChart.summary(run([null])), '1 cycle, no connect time, 1 connection failure, 0 command failures');
    });

    test('the caption of a merged graph says how many cycles a point is the slowest of', () {
      expect(SoakChart.runCaption(136, 136), 'Milliseconds, for each cycle of the run');
      expect(SoakChart.runCaption(300, 136), 'Milliseconds, each point the slowest of up to 3 cycles');
      expect(SoakChart.runCaption(137, 136), 'Milliseconds, each point the slowest of up to 2 cycles');
    });

    test('the histogram names its band and the cycles it leaves out', () {
      final samples = run([601, 650, 700, null]);
      final histogram = SoakChart.histogram(samples);

      expect(SoakChart.distributionCaption(histogram), 'Number of cycles in each 10 ms band');
      expect(SoakChart.distributionNote(histogram, samples.length), '3 of 4 cycles. A cycle that failed before it connected has no connect time.');
      expect(SoakChart.distributionNote(SoakChart.histogram(run([601, 650])), 2), isNull);
      expect(SoakChart.distributionCaption(SoakChart.histogram(run([null]))), 'Number of cycles in each band of connect time');
    });

    test('the selected cycle is described by its number, start time, connect time, and outcome', () {
      final columns = SoakChart.columns(run([500, null, 812], commandFailed: {3}), 10);

      expect(SoakChart.callout(columns[0]), (first: 'Cycle 1 at 21:02:41', second: '500 ms'));
      expect(SoakChart.callout(columns[1]), (first: 'Cycle 2 at 21:02:45', second: 'connection failed'));
      expect(SoakChart.callout(columns[2]), (first: 'Cycle 3 at 21:02:49', second: '812 ms, command failed'));
    });

    test('a merged column is described as a range of cycles', () {
      final samples = run([for (var index = 0; index < 300; index++) 600.0 + index], commandFailed: {300});

      final columns = SoakChart.columns(samples, 136);

      expect(columns, hasLength(136));
      expect(SoakChart.callout(columns[135]), (first: 'Cycles 299 to 300', second: 'slowest 899 ms, 1 failed'));
      expect(SoakChart.callout(columns[0]), (first: 'Cycles 1 to 3', second: 'slowest 602 ms'));
    });

    test('numbers have a comma between each group of three digits', () {
      expect(SoakChart.grouped(0), '0');
      expect(SoakChart.grouped(999), '999');
      expect(SoakChart.grouped(1201), '1,201');
      expect(SoakChart.grouped(1234567), '1,234,567');
      expect(SoakChart.milliseconds(3560.6), '3,561');
    });
  });

  group('csv', () {
    test('the file has a line for each cycle and an empty connect time for a failed connection', () {
      final offset = start.timeZoneOffset;
      final minutes = offset.inMinutes.abs();
      final zone = '${offset.isNegative ? '-' : '+'}${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

      final lines = SoakCsv.write(run([700.04, null, 812.46], commandFailed: {3})).split('\n');

      expect(lines, [
        'cycle,started,connect_ms,result',
        '1,2026-12-01T21:02:41.000$zone,700.0,passed',
        '2,2026-12-01T21:02:45.000$zone,,connection_failed',
        '3,2026-12-01T21:02:49.000$zone,812.5,command_failed',
        '',
      ]);
    });

    test('the start time has milliseconds, and a connect time over 1,000 ms has no separator', () {
      final sample = SoakSample(47, DateTime(2026, 12, 1, 21, 6, 8, 412), const Duration(microseconds: 1640200), SoakResult.passed);

      expect(SoakCsv.write([sample]).split('\n')[1], matches(RegExp(r'^47,2026-12-01T21:06:08\.412[+-]\d\d:\d\d,1640\.2,passed$')));
    });

    test('a file is named for the start of its run', () {
      expect(SoakCsv.fileName(start, 'csv'), 'zaffre-soak-20261201-210241.csv');
      expect(SoakCsv.fileName(DateTime(2026, 1, 2, 3, 4, 5), 'png'), 'zaffre-soak-20260102-030405.png');
      expect(SoakCsv.dateAndTime(start), '2026-12-01 21:02:41');
    });
  });
}
