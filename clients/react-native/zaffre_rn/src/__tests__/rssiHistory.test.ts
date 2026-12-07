// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { RssiColours, RssiHistory } from '../domain/rssiHistory';

/** Times are seconds after `start`. */
const start = Date.UTC(2026, 11, 1, 21, 0, 0);
const at = (seconds: number) => start + seconds * 1000;
const heard = (id: string, dbm: number, seconds: number) => ({ id, dbm, heard: at(seconds) });

describe('RssiHistory', () => {
  test('a reading is taken for each device once a second', () => {
    const history = RssiHistory.empty
      .add(at(0), [heard('a', -56, -0.1), heard('b', -71, -0.2)])
      .add(at(0.5), [heard('a', -40, 0.4)])
      .add(at(1), [heard('a', -58, 0.9), heard('b', -70, 0.8)]);

    expect(history.devices.get('a')).toEqual([
      { at: at(0), dbm: -56 },
      { at: at(1), dbm: -58 },
    ]);
    expect(history.devices.get('b')).toEqual([
      { at: at(0), dbm: -71 },
      { at: at(1), dbm: -70 },
    ]);
    expect(history.taken).toBe(at(1));
  });

  test('a call within a second of the last readings returns the same history', () => {
    const history = RssiHistory.empty.add(at(0), [heard('a', -56, 0)]);

    expect(history.add(at(0.9), [heard('a', -40, 0.8)])).toBe(history);
  });

  test('a device that was not heard since the last readings gets no reading', () => {
    const history = RssiHistory.empty.add(at(0), [heard('a', -56, -0.1)]).add(at(1), [heard('a', -56, -0.1)]);

    expect(history.devices.get('a')).toHaveLength(1);
  });

  test('a reading older than the window is dropped, and a device with none left is not listed', () => {
    const history = RssiHistory.empty
      .add(at(0), [heard('a', -56, 0), heard('b', -71, 0)])
      .add(at(30), [heard('a', -57, 30)])
      .add(at(60.5), [heard('a', -58, 60)]);

    expect(history.devices.get('a')).toEqual([
      { at: at(30), dbm: -57 },
      { at: at(60.5), dbm: -58 },
    ]);
    expect(history.devices.has('b')).toBe(false);
  });
});

describe('RssiColours', () => {
  test('a device gets the lowest free colour and keeps it while others are toggled', () => {
    let colours = RssiColours.empty.toggle('a').toggle('b').toggle('c');
    expect([colours.slotOf('a'), colours.slotOf('b'), colours.slotOf('c')]).toEqual([0, 1, 2]);

    colours = colours.toggle('a');
    expect(colours.slotOf('a')).toBeNull();
    expect(colours.slotOf('b')).toBe(1);

    colours = colours.toggle('d');
    expect(colours.slotOf('d')).toBe(0);
    expect(colours.slotOf('c')).toBe(2);
  });

  test('a ninth device takes the colour of the device that was coloured first', () => {
    let colours = RssiColours.empty;
    for (const id of ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']) colours = colours.toggle(id);

    colours = colours.toggle('i');

    expect(colours.slotOf('a')).toBeNull();
    expect(colours.slotOf('i')).toBe(0);
    expect(colours.slotOf('b')).toBe(1);
    expect(colours.slotOf('h')).toBe(7);
  });
});
