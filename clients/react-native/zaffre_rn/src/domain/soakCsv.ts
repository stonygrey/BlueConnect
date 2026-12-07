// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { SoakResult, SoakSample } from './soakSample';

/** The first line of the file that the Soak test page shares. */
export const soakCsvHeader = 'cycle,started,connect_ms,result';

const resultText: Record<SoakResult, string> = {
  passed: 'passed',
  connectionFailed: 'connection_failed',
  commandFailed: 'command_failed',
};

function padded(value: number, width: number): string {
  return String(value).padStart(width, '0');
}

/** The local date of `time` as `2026-12-01` when `separator` is "-", and `20261201` when it is empty. */
export function localDate(time: Date, separator: string): string {
  return [padded(time.getFullYear(), 4), padded(time.getMonth() + 1, 2), padded(time.getDate(), 2)].join(separator);
}

/** The local time of day of `ms`, milliseconds since the epoch, as `21:06:08`. */
export function localClock(ms: number): string {
  const time = new Date(ms);
  return `${padded(time.getHours(), 2)}:${padded(time.getMinutes(), 2)}:${padded(time.getSeconds(), 2)}`;
}

/** The local date and time of `ms` as `2026-12-01 21:06:08`. */
export function localDateTime(ms: number): string {
  return `${localDate(new Date(ms), '-')} ${localClock(ms)}`;
}

/** The local time of `ms` with its offset from UTC, as `2026-12-01T21:06:08.412-08:00`. */
export function localTimestamp(ms: number): string {
  const time = new Date(ms);
  const offset = -time.getTimezoneOffset();
  const minutes = Math.abs(offset);
  const zone = `${offset < 0 ? '-' : '+'}${padded(Math.floor(minutes / 60), 2)}:${padded(minutes % 60, 2)}`;
  return `${localDate(time, '-')}T${localClock(ms)}.${padded(time.getMilliseconds(), 3)}${zone}`;
}

/**
 * The name of a file shared from a run that started at `started`, for example
 * `zaffre-soak-20261201-210241.csv`. The CSV file and the image of one run
 * have the same name and differ in `extension`.
 */
export function soakFileName(started: number, extension: string): string {
  return `zaffre-soak-${localDate(new Date(started), '')}-${localClock(started).replaceAll(':', '')}.${extension}`;
}

/**
 * The samples of a run as a CSV file: `soakCsvHeader`, then one line for each
 * sample, for example `47,2026-12-01T21:06:08.412-08:00,1640.2,passed`. The
 * start time is local time with its offset from UTC. `connect_ms` is empty
 * for a cycle that failed before its connection was made. The result is
 * `passed`, `connection_failed`, or `command_failed`. Every line ends with a
 * line feed. No `Intl` formatter writes the numbers or the dates, so the file
 * does not depend on the phone's region.
 */
export function soakCsv(samples: readonly SoakSample[]): string {
  let text = `${soakCsvHeader}\n`;
  for (const sample of samples) {
    const connect = sample.connectMs === null ? '' : sample.connectMs.toFixed(1);
    text += `${sample.cycle},${localTimestamp(sample.started)},${connect},${resultText[sample.result]}\n`;
  }
  return text;
}
