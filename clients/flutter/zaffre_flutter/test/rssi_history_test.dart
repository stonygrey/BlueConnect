// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';
import 'package:zaffre_flutter/domain/rssi_history.dart';

final start = DateTime.utc(2026, 12, 1, 21);

/// A time [seconds] after [start].
DateTime at(double seconds) => start.add(Duration(milliseconds: (seconds * 1000).round()));

({String id, int dbm, DateTime heard}) heard(String id, int dbm, double seconds) => (id: id, dbm: dbm, heard: at(seconds));

void main() {
  group('history', () {
    test('a reading is taken for each device once a second', () {
      final history = RssiHistory.empty
          .add(at(0), [heard('a', -56, -0.1), heard('b', -71, -0.2)])
          .add(at(0.5), [heard('a', -40, 0.4)])
          .add(at(1), [heard('a', -58, 0.9), heard('b', -70, 0.8)]);

      expect(history.devices['a'], [RssiReading(at(0), -56), RssiReading(at(1), -58)]);
      expect(history.devices['b'], [RssiReading(at(0), -71), RssiReading(at(1), -70)]);
      expect(history.taken, at(1));
    });

    test('a call within a second of the last readings returns the same history', () {
      final history = RssiHistory.empty.add(at(0), [heard('a', -56, 0)]);

      expect(history.add(at(0.9), [heard('a', -40, 0.8)]), same(history));
    });

    test('a device that was not heard since the last readings gets no reading', () {
      final history = RssiHistory.empty.add(at(0), [heard('a', -56, -0.1)]).add(at(1), [heard('a', -56, -0.1)]);

      expect(history.devices['a'], hasLength(1));
    });

    test('a reading older than the window is dropped, and a device with none left is not listed', () {
      final history = RssiHistory.empty
          .add(at(0), [heard('a', -56, 0), heard('b', -71, 0)])
          .add(at(30), [heard('a', -57, 30)])
          .add(at(60.5), [heard('a', -58, 60)]);

      expect(history.devices['a'], [RssiReading(at(30), -57), RssiReading(at(60.5), -58)]);
      expect(history.devices.containsKey('b'), isFalse);
    });

    test('a reading exactly as old as the window is kept', () {
      final history = RssiHistory.empty.add(at(0), [heard('a', -56, 0)]).add(at(60), [heard('a', -57, 59)]);

      expect(history.devices['a'], hasLength(2));
    });

    test('the empty history has no device and no time', () {
      expect(RssiHistory.empty.devices, isEmpty);
      expect(RssiHistory.empty.taken, isNull);
    });
  });

  group('scale', () {
    test('the scale is from -30 dBm at the top to -100 dBm at the bottom, and a reading outside it is at its nearer end', () {
      expect(RssiHistory.fromTop(-30), 0);
      expect(RssiHistory.fromTop(-65), 0.5);
      expect(RssiHistory.fromTop(-100), 1);
      expect(RssiHistory.fromTop(-120), 1);
      expect(RssiHistory.fromTop(-20), 0);
    });

    test('the time axis is from 60 seconds ago at the left to now at the right', () {
      expect(RssiHistory.across(at(60), at(60)), 1);
      expect(RssiHistory.across(at(30), at(60)), 0.5);
      expect(RssiHistory.across(at(0), at(60)), 0);
      expect(RssiHistory.across(at(-5), at(60)), 0);
    });
  });

  group('colours', () {
    test('a device gets the lowest free colour and keeps it while others are toggled', () {
      var colours = RssiColours.empty.toggle('a').toggle('b').toggle('c');
      expect([colours.slotOf('a'), colours.slotOf('b'), colours.slotOf('c')], [0, 1, 2]);

      colours = colours.toggle('a');
      expect(colours.slotOf('a'), isNull);
      expect(colours.slotOf('b'), 1);

      colours = colours.toggle('d');
      expect(colours.slotOf('d'), 0);
      expect(colours.slotOf('c'), 2);
    });

    test('a ninth device takes the colour of the device that was coloured first', () {
      var colours = RssiColours.empty;
      for (final id in ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']) {
        colours = colours.toggle(id);
      }

      colours = colours.toggle('i');

      expect(colours.slotOf('a'), isNull);
      expect(colours.slotOf('i'), 0);
      expect(colours.slotOf('b'), 1);
      expect(colours.slotOf('h'), 7);

      // The device coloured first is now b, so a tenth device takes slot 1.
      colours = colours.toggle('j');
      expect(colours.slotOf('b'), isNull);
      expect(colours.slotOf('j'), 1);
    });

    test('a toggle returns another instance and leaves the first as it was', () {
      final one = RssiColours.empty.toggle('a');
      final two = one.toggle('a');

      expect(one.slotOf('a'), 0);
      expect(two.slotOf('a'), isNull);
    });
  });
}
