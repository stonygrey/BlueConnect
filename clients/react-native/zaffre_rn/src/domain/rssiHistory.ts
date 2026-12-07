// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/** The signal strength of a device's latest advertisement at one moment. `at` is milliseconds since the epoch. */
export interface RssiReading {
  readonly at: number;
  readonly dbm: number;
}

/** A scanned device as `RssiHistory.add` takes it: its scanner id, its latest RSSI, and when its latest advertisement arrived. */
export interface HeardDevice {
  readonly id: string;
  readonly dbm: number;
  readonly heard: number;
}

/**
 * The signal strength of each scanned device over the last `windowMs`, which
 * the device list page draws as a graph. An instance does not change. `add`
 * returns the next one, so a component can compare two histories by identity.
 */
export class RssiHistory {
  /** How far back the history goes. The graph is watched while a phone or a board is moved, and a minute shows that movement. */
  static readonly windowMs = 60_000;

  /**
   * The time between readings. A device advertises about ten times a second
   * at the default interval of 100 ms, and the graph has room for one point a
   * second.
   */
  static readonly periodMs = 1_000;

  static readonly empty = new RssiHistory(new Map(), Number.NEGATIVE_INFINITY);

  private constructor(
    /** The readings of each device by its scanner id, oldest first. A device with no reading in the window is not listed. */
    readonly devices: ReadonlyMap<string, readonly RssiReading[]>,
    /** When the latest readings were taken. */
    readonly taken: number
  ) {}

  /**
   * The history at `now`. Less than `periodMs` after the last readings, it is
   * this instance. Otherwise each device that was heard since the last
   * readings gets one reading, and every reading older than `windowMs` is
   * dropped. A device that was not heard gets none, so its line stops where
   * its advertisements did.
   */
  add(now: number, devices: Iterable<HeardDevice>): RssiHistory {
    if (now - this.taken < RssiHistory.periodMs) return this;

    const cutoff = now - RssiHistory.windowMs;
    const next = new Map<string, readonly RssiReading[]>();
    for (const [id, readings] of this.devices) {
      const kept = readings.filter((reading) => reading.at >= cutoff);
      if (kept.length > 0) next.set(id, kept);
    }
    for (const device of devices) {
      if (device.heard > this.taken) {
        next.set(device.id, [...(next.get(device.id) ?? []), { at: now, dbm: device.dbm }]);
      }
    }
    return new RssiHistory(next, now);
  }
}

/**
 * Which devices have a coloured line in the signal strength graph, and which
 * of the `slots` colours each has. A device keeps its colour until it is
 * toggled off or its colour is taken, so the lines are not repainted when
 * another device is toggled. An instance does not change. Nothing writes it
 * to storage, so every line is grey again after the app restarts.
 */
export class RssiColours {
  /** How many colours there are. `Palette.series` has one colour for each slot. */
  static readonly slots = 8;

  static readonly empty = new RssiColours([]);

  /** Device id and slot, in the order the devices were coloured. */
  private constructor(private readonly coloured: readonly { readonly id: string; readonly slot: number }[]) {}

  /** The device's slot, from 0, or null when its line is grey. */
  slotOf(id: string): number | null {
    return this.coloured.find((entry) => entry.id === id)?.slot ?? null;
  }

  /**
   * Removes the device's colour, or gives it the lowest slot that is free.
   * When every slot is taken, the device that was coloured first loses its
   * colour and this device gets that slot.
   */
  toggle(id: string): RssiColours {
    if (this.slotOf(id) !== null) {
      return new RssiColours(this.coloured.filter((entry) => entry.id !== id));
    }
    if (this.coloured.length === RssiColours.slots) {
      return new RssiColours([...this.coloured.slice(1), { id, slot: this.coloured[0].slot }]);
    }
    let free = 0;
    while (this.coloured.some((entry) => entry.slot === free)) free++;
    return new RssiColours([...this.coloured, { id, slot: free }]);
  }
}
