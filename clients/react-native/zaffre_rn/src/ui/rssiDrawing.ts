// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { RssiHistory, type RssiColours, type RssiReading } from '../domain/rssiHistory';
import { unit, type Drawing, type Shape } from './drawing';
import type { Palette } from './theme';

/** The bottom of the scale, in dBm. A weaker reading is drawn on the baseline. */
export const weakestDbm = -100;

/** The top of the scale, in dBm. A stronger reading is drawn at the top. */
export const strongestDbm = -30;

// The layout, in units from the top left corner. The labels of the vertical
// axis end at `gutter` and the plot starts at `left`. `right` is room for
// the disc at the end of a coloured line.
const gutter = 30;
const left = 38;
const plotWidth = 290;
const right = 8;
const plotTop = 8;
const plotHeight = 140;
const labelBase = plotTop + plotHeight + 15;
const labelSize = 11;

function x(at: number, now: number): number {
  return left + Math.min(1, Math.max(0, 1 - (now - at) / RssiHistory.windowMs)) * plotWidth;
}

function y(dbm: number): number {
  return plotTop + ((strongestDbm - Math.min(strongestDbm, Math.max(weakestDbm, dbm))) / (strongestDbm - weakestDbm)) * plotHeight;
}

function path(readings: readonly RssiReading[], now: number): string {
  let d = '';
  for (const reading of readings) {
    d += `${d.length === 0 ? 'M' : 'L'}${unit(x(reading.at, now))} ${unit(y(reading.dbm))}`;
  }
  // A device with one reading gets a line of no length, which the round line cap draws as a dot.
  if (readings.length === 1) {
    d += `L${unit(x(readings[0].at, now))} ${unit(y(readings[0].dbm))}`;
  }
  return d;
}

/** The accessible label of the graph, for example "Signal strength of 3 devices over the last 60 seconds". */
export function rssiSummary(history: RssiHistory): string {
  const count = history.devices.size;
  return `Signal strength of ${count} ${count === 1 ? 'device' : 'devices'} over the last ${RssiHistory.windowMs / 1000} seconds`;
}

/**
 * The signal strength graph of the device list page: one line for each
 * device of `history` over the last `RssiHistory.windowMs`, on a fixed scale
 * from `weakestDbm` to `strongestDbm`. Every device is drawn. A room can hold
 * twenty devices and there are eight colours that can be told apart, so a
 * line is grey until the user colours it from the list. The grey lines are
 * drawn first and the coloured lines over them, each on a wider line of the
 * card's colour that separates it from the lines it crosses. The devices are
 * taken in order of id, so the lines are stacked the same way each time.
 *
 * The graph prints no device names. The marker in a device's row of the list
 * has the colour of its line, and a name at the end of a line would move
 * with every reading. The graph has no file form and is not shared.
 */
export function rssiGraph(history: RssiHistory, colours: RssiColours, palette: Palette): Drawing {
  const shapes: Shape[] = [];
  const now = history.taken;
  const text = (at: number, base: number, anchor: 'start' | 'middle' | 'end', value: string): Shape => ({
    kind: 'text',
    x: at,
    y: base,
    anchor,
    fill: palette.muted,
    text: value,
    size: labelSize,
    weight: '400',
  });

  for (let dbm = weakestDbm; dbm < strongestDbm; dbm += 20) {
    shapes.push({ kind: 'line', x1: left, y1: y(dbm), x2: left + plotWidth, y2: y(dbm), stroke: dbm === weakestDbm ? palette.muted : palette.border });
    shapes.push(text(gutter, y(dbm) + 4, 'end', String(dbm)));
  }
  shapes.push(text(left, labelBase, 'start', `${RssiHistory.windowMs / 1000} s ago`));
  shapes.push(text(left + plotWidth / 2, labelBase, 'middle', `${RssiHistory.windowMs / 2000} s`));
  shapes.push(text(left + plotWidth, labelBase, 'end', 'now'));

  const devices = [...history.devices].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));

  let grey = '';
  for (const [id, readings] of devices) {
    if (colours.slotOf(id) === null) grey += path(readings, now);
  }
  if (grey.length > 0) {
    shapes.push({ kind: 'path', d: grey, stroke: palette.muted, strokeWidth: 1, strokeOpacity: 0.55 });
  }

  // The disc at the end of a coloured line marks its latest reading. The
  // discs are drawn after every line, so no line covers one.
  const ends: Shape[] = [];
  for (const [id, readings] of devices) {
    const slot = colours.slotOf(id);
    if (slot === null) continue;

    const colour = palette.series[slot];
    const d = path(readings, now);
    shapes.push({ kind: 'path', d, stroke: palette.card, strokeWidth: 5 });
    shapes.push({ kind: 'path', d, stroke: colour, strokeWidth: 2 });
    const last = readings[readings.length - 1];
    ends.push({ kind: 'circle', cx: x(last.at, now), cy: y(last.dbm), r: 5, fill: colour, stroke: palette.card, strokeWidth: 2 });
  }
  shapes.push(...ends);

  return { width: left + plotWidth + right, height: labelBase + 5, shapes };
}
