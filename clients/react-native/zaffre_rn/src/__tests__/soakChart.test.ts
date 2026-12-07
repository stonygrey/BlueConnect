// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { axisStep, columnOf, countAxis, soakAxis, soakColumns, soakHistogram, soakSummary } from '../domain/soakChart';
import { soakCsv, soakFileName } from '../domain/soakCsv';
import { run, runStart } from './soakRun';

describe('soakColumns', () => {
  test('a short run has one column for each cycle', () => {
    const columns = soakColumns(run(700, null, 820), 10);

    expect(columns).toHaveLength(3);
    expect(columns[0]).toEqual({ firstCycle: 1, lastCycle: 1, started: runStart, connectMs: 700, connectionFailures: 0, commandFailures: 0 });
    expect(columns[1]).toEqual({ firstCycle: 2, lastCycle: 2, started: runStart + 4_000, connectMs: null, connectionFailures: 1, commandFailures: 0 });
    expect(columns[2].firstCycle).toBe(3);
  });

  test('a long run is merged, and a column keeps its slowest cycle and its failures', () => {
    const samples = run(700, 900, null, 650, 610, 1640);
    samples[4] = { ...samples[4], result: 'commandFailed' };

    const columns = soakColumns(samples, 3);

    expect(columns).toEqual([
      { firstCycle: 1, lastCycle: 2, started: runStart, connectMs: 900, connectionFailures: 0, commandFailures: 0 },
      { firstCycle: 3, lastCycle: 4, started: runStart + 8_000, connectMs: 650, connectionFailures: 1, commandFailures: 0 },
      { firstCycle: 5, lastCycle: 6, started: runStart + 16_000, connectMs: 1640, connectionFailures: 0, commandFailures: 1 },
    ]);
  });

  test('a column of cycles that all failed to connect has no connect time', () => {
    const columns = soakColumns(run(null, null, 700, 710), 2);

    expect(columns[0].connectMs).toBeNull();
    expect(columns[0].connectionFailures).toBe(2);
  });

  test('sample i of n is in column i * limit / n', () => {
    expect(columnOf(7, 8, 136)).toBe(7);
    expect(columnOf(0, 300, 136)).toBe(0);
    expect(columnOf(150, 300, 136)).toBe(68);
    expect(columnOf(299, 300, 136)).toBe(135);
  });
});

describe('the axes', () => {
  test.each([
    [0, 50],
    [200, 50],
    [201, 100],
    [756, 250],
    [1640, 500],
    [2001, 1000],
    [30000, 10000],
  ])('the step for %d from 50 is %d: the first of 50, 100, 250, 500 that reaches it in four steps', (longest, step) => {
    expect(axisStep(longest, 50)).toBe(step);
  });

  test.each([
    [0, 10, 1],
    [80, 20, 4],
    [3561, 1000, 4],
    [4141, 1000, 5],
    [5001, 2000, 3],
    [30000, 10000, 3],
  ])('the time axis for %d ms has a step of %d and %d gridlines', (longest, step, divisions) => {
    expect(soakAxis(longest, 10)).toEqual({ step, divisions });
  });

  test.each([
    [0, 1, 1],
    [1, 1, 2],
    [4, 1, 5],
    [9, 5, 3],
    [95, 50, 3],
    [143, 50, 4],
    [150, 50, 4],
    [1200, 500, 3],
  ])('the count axis for %d has a step of %d and %d gridlines, and its top is 18 of 140 units or more above the bar', (tallest, step, divisions) => {
    expect(countAxis(tallest, 140, 18)).toEqual({ step, divisions });
    expect((tallest * 140) / (step * divisions)).toBeLessThanOrEqual(140 - 18);
  });

  test.each([
    [4, 1],
    [5, 2],
    [37, 10],
    [41, 20],
  ])('the count step for %d is %d: the first of 1, 2, 5, 10 that reaches it in four steps', (tallest, step) => {
    expect(axisStep(tallest, 1)).toBe(step);
  });
});

describe('soakHistogram', () => {
  test('each connect time is counted into its band, and a time on a boundary into the upper band', () => {
    const histogram = soakHistogram(run(601, 650, 699.9, 700, 812, null, 1640));

    expect(histogram.lowerBound).toBe(600);
    expect(histogram.bandWidth).toBe(100);
    expect(histogram.counts.join(',')).toBe('3,1,1,0,0,0,0,0,0,0,1');
  });

  test('times that are close together get narrow bands', () => {
    const histogram = soakHistogram(run(601, 615, 688));

    expect(histogram.lowerBound).toBe(600);
    expect(histogram.bandWidth).toBe(10);
    expect(histogram.counts).toHaveLength(9);
  });

  test('a run with no connect time has no band', () => {
    expect(soakHistogram(run(null, null)).counts).toHaveLength(0);
  });
});

describe('soakSummary', () => {
  test('the sentence has singular and plural nouns and grouped digits', () => {
    const times = Array.from({ length: 80 }, (_, index) => (index === 0 ? 601 : index === 1 ? 1640 : 700) as number | null);
    times[10] = null;
    times[11] = null;
    const samples = run(...times);
    samples[20] = { ...samples[20], result: 'commandFailed' };

    expect(soakSummary(samples)).toBe('80 cycles, connect time 601 to 1,640 ms, 2 connection failures, 1 command failure');
  });

  test('a run of one failed cycle has no connect time', () => {
    expect(soakSummary(run(null))).toBe('1 cycle, no connect time, 1 connection failure, 0 command failures');
  });
});

describe('soakCsv', () => {
  test('the file has a line for each cycle and an empty connect time for a failed connection', () => {
    const samples = run(700.04, null, 812.46);
    samples[2] = { ...samples[2], result: 'commandFailed' };
    const offset = -new Date(runStart).getTimezoneOffset();
    const two = (value: number) => String(value).padStart(2, '0');
    const zone = `${offset < 0 ? '-' : '+'}${two(Math.floor(Math.abs(offset) / 60))}:${two(Math.abs(offset) % 60)}`;

    expect(soakCsv(samples).split('\n')).toEqual([
      'cycle,started,connect_ms,result',
      `1,2026-12-01T21:02:41.000${zone},700.0,passed`,
      `2,2026-12-01T21:02:45.000${zone},,connection_failed`,
      `3,2026-12-01T21:02:49.000${zone},812.5,command_failed`,
      '',
    ]);
  });

  test('the start time keeps its milliseconds', () => {
    const [sample] = run(1640.2);

    expect(soakCsv([{ ...sample, cycle: 47, started: runStart + 412 }]).split('\n')[1]).toMatch(/^47,2026-12-01T21:02:41\.412[+-]\d\d:\d\d,1640\.2,passed$/);
  });

  test('a file is named for the start of its run', () => {
    expect(soakFileName(runStart, 'csv')).toBe('zaffre-soak-20261201-210241.csv');
    expect(soakFileName(runStart, 'svg')).toBe('zaffre-soak-20261201-210241.svg');
  });
});
