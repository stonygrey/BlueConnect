// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/**
 * The connect times of the cycles of a soak run whose connection was made.
 * `SoakLoop` adds a cycle's time when its connection is made and adds nothing
 * for a cycle that failed before it, so `averageMs` is the mean of the
 * connects only. The average is the total divided by the count, rather than
 * an average updated in place, so it does not depend on the order or the
 * number of earlier updates. An instance does not change. `add` returns the
 * next one.
 */
export class ConnectAverage {
  static readonly empty = new ConnectAverage(0, 0);

  private constructor(
    readonly count: number,
    readonly totalMs: number
  ) {}

  add(ms: number): ConnectAverage {
    return new ConnectAverage(this.count + 1, this.totalMs + ms);
  }

  /** The mean connect time in milliseconds, or null before the first connect. */
  get averageMs(): number | null {
    return this.count === 0 ? null : this.totalMs / this.count;
  }
}
