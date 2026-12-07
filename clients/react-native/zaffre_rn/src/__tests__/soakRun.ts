// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { SoakSample } from '../domain/soakSample';

/** When cycle 1 of every run built by `run` starts: 21:02:41 local time on 2026-12-01. */
export const runStart = new Date(2026, 11, 1, 21, 2, 41).getTime();

/**
 * A sample for each argument: a connect time in milliseconds, or null for a
 * cycle whose connection failed. Each cycle starts 4 seconds after the one
 * before it.
 */
export function run(...milliseconds: (number | null)[]): SoakSample[] {
  return milliseconds.map((time, index) => ({
    cycle: index + 1,
    started: runStart + 4_000 * index,
    connectMs: time,
    result: time === null ? 'connectionFailed' : 'passed',
  }));
}
