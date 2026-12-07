// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/**
 * How one cycle of the soak loop ended. `passed`: the connection was made and
 * MCUmgr's os echo returned the text it was sent. `connectionFailed`: the
 * cycle threw outside the command, while it read the registration, looked the
 * device up, or connected. `commandFailed`: the connection was made and the
 * os echo failed or returned other text.
 */
export type SoakResult = 'passed' | 'connectionFailed' | 'commandFailed';

/**
 * One finished cycle of the soak loop. `cycle` counts from 1. `started` is
 * milliseconds since the epoch. `connectMs` is null for a cycle that failed
 * before its connection was made.
 */
export interface SoakSample {
  readonly cycle: number;
  readonly started: number;
  readonly connectMs: number | null;
  readonly result: SoakResult;
}
