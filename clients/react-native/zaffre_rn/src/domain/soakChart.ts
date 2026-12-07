// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { SoakSample } from './soakSample';

/**
 * The two graphs of the Soak test page. `run` is connect time against the
 * cycle number, with the failed cycles marked under it. `distribution` is how
 * many cycles had a connect time in each band of milliseconds.
 */
export type SoakView = 'run' | 'distribution';

/**
 * One point of the graph of connect time against the cycle number. It is one
 * cycle while the run has no more cycles than the graph has columns. In a
 * longer run it is several cycles in a row, `started` is the start of the
 * first of them, and `connectMs` is the longest of theirs.
 */
export interface SoakColumn {
  readonly firstCycle: number;
  readonly lastCycle: number;
  readonly started: number;
  readonly connectMs: number | null;
  readonly connectionFailures: number;
  readonly commandFailures: number;
}

/**
 * The connect times of a run counted into bands of `bandWidth` milliseconds.
 * The first band starts at `lowerBound`. `counts` is empty when no cycle of
 * the run has a connect time.
 */
export interface SoakHistogram {
  readonly lowerBound: number;
  readonly bandWidth: number;
  readonly counts: readonly number[];
}

/** The column that holds the sample at `index` of `count` samples. */
export function columnOf(index: number, count: number, limit: number): number {
  return count <= limit ? index : Math.floor((index * limit) / count);
}

/**
 * The samples as at most `limit` columns, in cycle order. A run of more
 * cycles than that is divided into `limit` groups of neighbouring cycles. A
 * column keeps the longest connect time of its group, because a slow
 * connection is what the graph is read for, and it keeps the count of each
 * kind of failure.
 */
export function soakColumns(samples: readonly SoakSample[], limit: number): SoakColumn[] {
  const columns: SoakColumn[] = [];
  samples.forEach((sample, index) => {
    const at = columnOf(index, samples.length, limit);
    const connectionFailures = sample.result === 'connectionFailed' ? 1 : 0;
    const commandFailures = sample.result === 'commandFailed' ? 1 : 0;
    const current = columns[at];
    columns[at] =
      current === undefined
        ? { firstCycle: sample.cycle, lastCycle: sample.cycle, started: sample.started, connectMs: sample.connectMs, connectionFailures, commandFailures }
        : {
            ...current,
            lastCycle: sample.cycle,
            connectMs: longer(current.connectMs, sample.connectMs),
            connectionFailures: current.connectionFailures + connectionFailures,
            commandFailures: current.commandFailures + commandFailures,
          };
  });
  return columns;
}

/**
 * The distance between the gridlines of an axis that reaches `largest` with
 * `divisions` of them above zero or fewer. It is the first value of
 * `smallest` times 1, 2, 5, 10, 20, 50 and so on that is large enough.
 */
export function axisStep(largest: number, smallest: number, divisions = 4): number {
  let step = smallest;
  for (let doublings = 0; step * divisions < largest; doublings++) {
    // From a value that starts with 2, the next is 5, which is 2.5 times it.
    step = doublings % 3 === 1 ? (step * 5) / 2 : step * 2;
  }
  return step;
}

/**
 * The gridlines of a vertical axis that reaches `largest`: the distance
 * between them from `axisStep`, and how many of them are above zero, which is
 * `most` or fewer. The count varies so that the largest value is in the top
 * third of the axis or higher. An axis has one gridline above zero when
 * `largest` is 0.
 */
export function soakAxis(largest: number, smallest: number, most = 5): { step: number; divisions: number } {
  const step = axisStep(largest, smallest, most);
  return { step, divisions: Math.max(1, Math.ceil(largest / step)) };
}

/**
 * The gridlines of the histogram's count axis, from `soakAxis`. The count of
 * the tallest bar is printed above that bar and is `countRoom` high on a plot
 * `plotHeight` high. The axis is the one for a bar that much taller than
 * `tallest`, so the count is under the top gridline.
 */
export function countAxis(tallest: number, plotHeight: number, countRoom: number): { step: number; divisions: number } {
  return soakAxis((tallest * plotHeight) / (plotHeight - countRoom), 1);
}

/**
 * The connect times in at most `limit` bands. The band width is the smallest
 * of 10, 20, 50, 100 ms and so on that covers the shortest and the longest
 * time in that many bands. A time on the boundary of two bands is counted in
 * the upper one.
 */
export function soakHistogram(samples: readonly SoakSample[], limit = 12): SoakHistogram {
  const times: number[] = [];
  for (const sample of samples) {
    if (sample.connectMs !== null) times.push(sample.connectMs);
  }
  if (times.length === 0) return { lowerBound: 0, bandWidth: 0, counts: [] };

  let shortest = times[0];
  let longest = times[0];
  for (const time of times) {
    shortest = Math.min(shortest, time);
    longest = Math.max(longest, time);
  }
  const band = (ms: number, width: number) => Math.floor(ms / width);
  let width = 10;
  for (let doublings = 0; band(longest, width) - band(shortest, width) + 1 > limit; doublings++) {
    width = doublings % 3 === 1 ? (width * 5) / 2 : width * 2;
  }
  const first = band(shortest, width);
  const counts = new Array<number>(band(longest, width) - first + 1).fill(0);
  for (const time of times) counts[band(time, width) - first]++;
  return { lowerBound: first * width, bandWidth: width, counts };
}

/**
 * The run in one sentence, for example "80 cycles, connect time 601 to 1,640
 * ms, 2 connection failures, 1 command failure". It is the accessible label
 * of the page's graph and a line of the shared image.
 */
export function soakSummary(samples: readonly SoakSample[]): string {
  let connectionFailures = 0;
  let commandFailures = 0;
  let shortest: number | null = null;
  let longest: number | null = null;
  for (const sample of samples) {
    connectionFailures += sample.result === 'connectionFailed' ? 1 : 0;
    commandFailures += sample.result === 'commandFailed' ? 1 : 0;
    if (sample.connectMs !== null) {
      shortest = shortest === null ? sample.connectMs : Math.min(shortest, sample.connectMs);
      longest = longest === null ? sample.connectMs : Math.max(longest, sample.connectMs);
    }
  }
  const times = shortest === null || longest === null ? 'no connect time' : `connect time ${grouped(shortest)} to ${grouped(longest)} ms`;
  return `${counted(samples.length, 'cycle')}, ${times}, ${counted(connectionFailures, 'connection failure')}, ${counted(commandFailures, 'command failure')}`;
}

/**
 * `value` rounded to a whole number, with a comma between each group of
 * three digits. The text is the same in every region the phone is set to.
 */
export function grouped(value: number): string {
  return String(Math.round(value)).replace(/\B(?=(\d{3})+$)/g, ',');
}

/** A count and its noun, for example "1 cycle" and "1,208 cycles". */
export function counted(count: number, noun: string): string {
  return `${grouped(count)} ${noun}${count === 1 ? '' : 's'}`;
}

function longer(a: number | null, b: number | null): number | null {
  if (a === null) return b;
  if (b === null) return a;
  return a >= b ? a : b;
}
