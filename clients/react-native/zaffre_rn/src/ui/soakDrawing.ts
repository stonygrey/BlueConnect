// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { axisStep, columnOf, countAxis, counted, grouped, soakAxis, soakColumns, soakHistogram, soakSummary, type SoakColumn, type SoakView } from '../domain/soakChart';
import { localClock, localDateTime } from '../domain/soakCsv';
import type { SoakSample } from '../domain/soakSample';
import { svgElements, unit, type Drawing, type Shape } from './drawing';
import type { Palette } from './theme';

/** The colours of a soak graph. */
export interface SoakPalette {
  readonly surface: string;
  readonly ink: string;
  readonly secondaryInk: string;
  readonly grid: string;
  readonly axis: string;
  readonly strip: string;
  readonly line: string;
  readonly connectionFailed: string;
  readonly commandFailed: string;
}

/** The colours of the graph on the Soak test page, from the light or the dark palette of the app. */
export function pagePalette(palette: Palette): SoakPalette {
  return {
    surface: palette.card,
    ink: palette.text,
    secondaryInk: palette.muted,
    grid: palette.border,
    axis: palette.muted,
    strip: palette.background,
    line: palette.primary,
    connectionFailed: palette.error,
    commandFailed: palette.warning,
  };
}

/**
 * Fixed colours on white for a shared file, which is opened outside the app
 * and has no theme. The line is the app's light primary colour.
 */
export const filePalette: SoakPalette = {
  surface: '#ffffff',
  ink: '#212121',
  secondaryInk: '#616161',
  grid: '#e0e0e0',
  axis: '#9e9e9e',
  strip: '#f5f5f5',
  line: '#0014a8',
  connectionFailed: '#c62828',
  commandFailed: '#e65100',
};

/**
 * A graph for the Soak test page. `caption` says what is drawn, and `note`
 * says which cycles are left out, when some are. `columns` is how many points
 * the graph of the `run` view has, and it is 0 for the other view. `tapArea`
 * is the part of the drawing that the page takes taps in: the plot and the
 * strip of failed cycles under it. Column `i` of `columns` is the `i`th equal
 * slice of its width.
 */
export interface SoakChartDrawing extends Drawing {
  readonly caption: string;
  readonly note: string | null;
  readonly columns: number;
  readonly tapArea: { readonly left: number; readonly top: number; readonly width: number; readonly height: number };
}

/** How many points the page's graph has at most. Its plot is 272 units wide, so points are 2 apart or more. */
export const pageColumns = 136;

/** How many points the shared image's graph has at most, on a plot 600 units wide. */
export const fileColumns = 300;

const pagePlotWidth = 272;
const filePlotWidth = 600;

// The layout of a graph, in units from its top left corner. The labels of
// the vertical axis end at `gutter`, and the plot starts at `left`. `right`
// is half the width of "100,000", which the distribution prints centred on
// the plot's right edge.
const gutter = 44;
const left = 52;
const right = 20;
const plotTop = 16;
const plotHeight = 140;
const stripTop = plotTop + plotHeight + 5;
const stripHeight = 20;
const labelBase = stripTop + stripHeight + 15;
const legendMiddle = labelBase + 18;
const height = legendMiddle + 12;
const labelSize = 11;

// The count of the distribution's tallest bar is a label in a rectangle 14
// high that starts 1 above the bar. `countRoom` is the least height between
// that bar and the top gridline. A `Drawing` is laid out without measuring
// its text, so the rectangle's width is worked out from `digitWidth` and
// `commaWidth`, the widest that Roboto, Helvetica, and Arial draw the two at
// `labelSize`.
const countRoom = 18;
const digitWidth = 6.3;
const commaWidth = 3.1;

/**
 * The graph of `view` for the Soak test page. `selected` is the column the
 * user tapped, and the graph marks it and prints its cycle, time, and outcome
 * beside it. A `selected` that is not a column of the graph marks nothing.
 */
export function soakPage(samples: readonly SoakSample[], view: SoakView, palette: SoakPalette, selected: number | null = null): SoakChartDrawing {
  const drawn = draw(samples, view, palette, pagePlotWidth, selected, pageColumns);
  return {
    width: left + pagePlotWidth + right,
    height,
    shapes: drawn.shapes,
    caption: drawn.caption,
    note: drawn.note,
    columns: drawn.columns,
    tapArea: { left, top: plotTop, width: pagePlotWidth, height: stripTop + stripHeight - plotTop },
  };
}

/**
 * A complete SVG document of the run for sharing: the device's name, the
 * start time, and the totals above the graph of `view`, in `filePalette`.
 * `device` is the name the Soak test page shows and `started` is the start of
 * the run. The file has no selection. SVG is the shared image format because
 * the graph is already a list of SVG shapes, and a PNG would need the native
 * view to be captured.
 */
export function soakFile(device: string, started: number, samples: readonly SoakSample[], view: SoakView): string {
  const margin = 20;
  const header = 92;
  const palette = filePalette;
  const width = margin + left + filePlotWidth + right + margin;
  const fullHeight = header + height + margin;
  const drawn = draw(samples, view, palette, filePlotWidth, null, fileColumns);

  const line = (y: number, text: string): Shape => ({ kind: 'text', x: margin, y, anchor: 'start', fill: palette.secondaryInk, text, size: 12, weight: '400' });
  const headerShapes: Shape[] = [
    { kind: 'rect', x: 0, y: 0, width, height: fullHeight, corner: 0, fill: palette.surface },
    { kind: 'text', x: margin, y: 30, anchor: 'start', fill: palette.ink, text: 'Soak test: connect time', size: 16, weight: '500' },
    line(50, `${device}, started ${localDateTime(started)}`),
    line(66, soakSummary(samples)),
    line(82, drawn.note === null ? drawn.caption : `${drawn.caption}. ${drawn.note}`),
  ];

  return (
    '<?xml version="1.0" encoding="UTF-8"?>\n' +
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${unit(width)} ${unit(fullHeight)}" width="${unit(width)}" height="${unit(fullHeight)}" font-family="Roboto, Helvetica, Arial, sans-serif">` +
    svgElements(headerShapes) +
    `<g transform="translate(${unit(margin)},${unit(header)})">${svgElements(drawn.shapes)}</g></svg>\n`
  );
}

interface Drawn {
  readonly shapes: Shape[];
  readonly columns: number;
  readonly caption: string;
  readonly note: string | null;
}

function draw(samples: readonly SoakSample[], view: SoakView, palette: SoakPalette, plotWidth: number, selected: number | null, limit: number): Drawn {
  return view === 'distribution' ? distribution(samples, palette, plotWidth) : overTheRun(samples, palette, plotWidth, selected, limit);
}

function label(x: number, y: number, anchor: 'start' | 'middle' | 'end', fill: string, text: string, weight: '400' | '500' = '400'): Shape {
  return { kind: 'text', x, y, anchor, fill, text, size: labelSize, weight };
}

/** The baseline, `divisions` gridlines above it, and their values at the left. */
function verticalAxis(shapes: Shape[], palette: SoakPalette, plotWidth: number, step: number, divisions: number): void {
  for (let tick = 0; tick <= divisions; tick++) {
    const y = plotTop + plotHeight - (tick * plotHeight) / divisions;
    shapes.push({ kind: 'line', x1: left, y1: y, x2: left + plotWidth, y2: y, stroke: tick === 0 ? palette.axis : palette.grid });
    shapes.push(label(gutter, y + 4, 'end', palette.secondaryInk, grouped(tick * step)));
  }
}

function overTheRun(samples: readonly SoakSample[], palette: SoakPalette, plotWidth: number, selected: number | null, limit: number): Drawn {
  const shapes: Shape[] = [];
  const columns = soakColumns(samples, limit);
  const longest = columns.reduce((most, column) => Math.max(most, column.connectMs ?? 0), 0);
  const { step, divisions } = soakAxis(longest, 10);
  verticalAxis(shapes, palette, plotWidth, step, divisions);

  shapes.push({ kind: 'rect', x: left, y: stripTop, width: plotWidth, height: stripHeight, corner: 4, fill: palette.strip });
  shapes.push(label(gutter, stripTop + 14, 'end', palette.secondaryInk, 'Failed'));
  shapes.push(label(gutter, labelBase, 'end', palette.secondaryInk, 'Cycle'));
  cycleLabels(shapes, palette, plotWidth, samples.length, columns.length, limit);

  const x = (column: number) => left + ((column + 0.5) * plotWidth) / columns.length;
  const y = (ms: number) => plotTop + plotHeight - (ms / (step * divisions)) * plotHeight;

  const marked = selected !== null && selected >= 0 && selected < columns.length ? selected : null;
  if (marked !== null) {
    shapes.push({ kind: 'line', x1: x(marked), y1: plotTop, x2: x(marked), y2: plotTop + plotHeight, stroke: palette.secondaryInk });
  }

  // One sub-path for each unbroken run of columns that have a connect time.
  // A run of one column is a line of no length, which the round line cap
  // draws as a dot.
  let path = '';
  let penDown = false;
  columns.forEach((column, index) => {
    if (column.connectMs === null) {
      penDown = false;
      return;
    }
    const point = `${unit(x(index))} ${unit(y(column.connectMs))}`;
    const alone = !penDown && (index + 1 === columns.length || columns[index + 1].connectMs === null);
    path += `${penDown ? 'L' : 'M'}${point}`;
    if (alone) path += `L${point}`;
    penDown = true;
  });
  if (path.length > 0) {
    shapes.push({ kind: 'path', d: path, stroke: palette.line, strokeWidth: 2 });
  }

  // The markers of neighbouring columns overlap in a run of more than 22
  // cycles, so each has an outline in the strip's colour that separates it
  // from the one under it.
  columns.forEach((column, index) => {
    if (column.connectionFailures > 0) connectionMarker(shapes, palette, x(index), stripTop + stripHeight / 2, palette.strip);
    if (column.commandFailures > 0) commandMarker(shapes, palette, x(index), stripTop + stripHeight / 2, palette.strip);
  });

  if (marked !== null) {
    const column = columns[marked];
    const at = column.connectMs === null ? null : y(column.connectMs);
    if (at !== null) {
      shapes.push({ kind: 'circle', cx: x(marked), cy: at, r: 5, fill: palette.line, stroke: palette.surface, strokeWidth: 2 });
    }
    callout(shapes, palette, plotWidth, x(marked), at, column);
  }

  connectionMarker(shapes, palette, left + 7, legendMiddle, palette.surface);
  shapes.push(label(left + 19, legendMiddle + 4, 'start', palette.secondaryInk, 'Connection failed'));
  commandMarker(shapes, palette, left + 137, legendMiddle, palette.surface);
  shapes.push(label(left + 149, legendMiddle + 4, 'start', palette.secondaryInk, 'Command failed'));

  const caption =
    samples.length <= limit
      ? 'Milliseconds, for each cycle of the run'
      : `Milliseconds, each point the slowest of up to ${Math.ceil(samples.length / limit)} cycles`;
  return { shapes, columns: columns.length, caption, note: null };
}

function distribution(samples: readonly SoakSample[], palette: SoakPalette, plotWidth: number): Drawn {
  const shapes: Shape[] = [];
  const histogram = soakHistogram(samples);
  const bands = histogram.counts.length;
  const tallest = histogram.counts.reduce((most, count) => Math.max(most, count), 0);
  const withTime = histogram.counts.reduce((sum, count) => sum + count, 0);

  const { step, divisions } = countAxis(tallest, plotHeight, countRoom);
  verticalAxis(shapes, palette, plotWidth, step, divisions);

  // This view has no strip of failures, so the labels of the horizontal
  // axis are directly under the baseline. The axis has no "ms" beside it:
  // the first label is centred on the plot's left edge and a label of three
  // digits reaches the gutter. The caption gives the unit.
  const edgeBase = plotTop + plotHeight + 15;

  if (bands > 0) {
    const band = plotWidth / bands;
    const bar = Math.min(24, Math.max(2, band - 4));
    const bottom = plotTop + plotHeight;
    let labelled = false;
    histogram.counts.forEach((count, index) => {
      if (count === 0) return;

      // A bar of one cycle on a tall axis would be under a unit high, so a bar is 2 or more.
      const barHeight = Math.max(2, (count / (step * divisions)) * plotHeight);
      const barLeft = left + index * band + (band - bar) / 2;
      const top = bottom - barHeight;
      const corner = Math.min(4, barHeight, bar / 2);
      shapes.push({
        kind: 'path',
        d:
          `M${unit(barLeft)} ${unit(bottom)}V${unit(top + corner)}Q${unit(barLeft)} ${unit(top)} ${unit(barLeft + corner)} ${unit(top)}` +
          `H${unit(barLeft + bar - corner)}Q${unit(barLeft + bar)} ${unit(top)} ${unit(barLeft + bar)} ${unit(top + corner)}V${unit(bottom)}Z`,
        fill: palette.line,
      });

      // The count is printed on the tallest bar only. The axis gives the others.
      if (count === tallest && !labelled) {
        labelled = true;
        barCount(shapes, palette, plotWidth, barLeft + bar / 2, top, grouped(count));
      }
    });

    const every = Math.floor((bands + 3) / 4);
    for (let edge = 0; edge <= bands; edge += every) {
      shapes.push(label(left + edge * band, edgeBase, 'middle', palette.secondaryInk, grouped(histogram.lowerBound + edge * histogram.bandWidth)));
    }
  }

  const caption = bands === 0 ? 'Number of cycles in each band of connect time' : `Number of cycles in each ${histogram.bandWidth} ms band`;
  const note =
    withTime === samples.length
      ? null
      : `${grouped(withTime)} of ${counted(samples.length, 'cycle')}. A cycle that failed before it connected has no connect time.`;
  return { shapes, columns: 0, caption, note };
}

/**
 * The count of the tallest bar, above that bar, whose top is at `barTop`.
 * The count is centred on `x`, the middle of the bar. Where that would put
 * part of it outside the plot, it is at the plot's edge. A gridline between
 * the bar and the top of the plot can be at the height of the count. The
 * rectangle in the surface colour behind the count covers that part of the
 * line.
 */
function barCount(shapes: Shape[], palette: SoakPalette, plotWidth: number, x: number, barTop: number, text: string): void {
  const commas = text.split(',').length - 1;
  const half = ((text.length - commas) * digitWidth + commas * commaWidth) / 2 + 2;
  const middle = Math.min(left + plotWidth - half, Math.max(left + half, x));
  shapes.push({ kind: 'rect', x: middle - half, y: barTop - 15, width: 2 * half, height: 14, corner: 0, fill: palette.surface });
  shapes.push(label(middle, barTop - 4, 'middle', palette.ink, text, '500'));
}

/**
 * Cycle numbers under the strip: cycle 1, and up to five round numbers after
 * it. Cycle 1 is left out when it would be closer than 24 units to the first
 * round number.
 */
function cycleLabels(shapes: Shape[], palette: SoakPalette, plotWidth: number, count: number, columns: number, limit: number): void {
  if (count === 0) return;

  const x = (cycle: number) => left + ((columnOf(cycle - 1, count, limit) + 0.5) * plotWidth) / columns;
  const step = axisStep(count, 1, 5);
  if (step > 1 && (step > count || x(step) - x(1) >= 24)) {
    shapes.push(label(x(1), labelBase, 'middle', palette.secondaryInk, '1'));
  }
  for (let cycle = step; cycle <= count; cycle += step) {
    shapes.push(label(x(cycle), labelBase, 'middle', palette.secondaryInk, grouped(cycle)));
  }
}

/**
 * The two lines of text for a selected column. The first is the cycle and
 * its start time, or the range of cycles in a long run. The second is the
 * connect time and the failures.
 */
export function calloutText(column: SoakColumn): [string, string] {
  const single = column.firstCycle === column.lastCycle;
  const first = single
    ? `Cycle ${grouped(column.firstCycle)} at ${localClock(column.started)}`
    : `Cycles ${grouped(column.firstCycle)} to ${grouped(column.lastCycle)}`;

  const parts: string[] = [];
  if (column.connectMs !== null) parts.push(`${single ? '' : 'slowest '}${grouped(column.connectMs)} ms`);
  if (single) {
    if (column.connectionFailures > 0) parts.push('connection failed');
    if (column.commandFailures > 0) parts.push('command failed');
  } else if (column.connectionFailures + column.commandFailures > 0) {
    parts.push(`${grouped(column.connectionFailures + column.commandFailures)} failed`);
  }
  return [first, parts.join(', ')];
}

/**
 * The box beside the selected column, with the text of `calloutText`. The
 * box is at the top of the plot, or at the bottom when the column's point,
 * at `y`, is in the part of the plot that the box covers at the top.
 */
function callout(shapes: Shape[], palette: SoakPalette, plotWidth: number, x: number, y: number | null, column: SoakColumn): void {
  const width = 168;
  const boxHeight = 38;
  const beside = x > left + plotWidth / 2 ? x - 8 - width : x + 8;
  const boxLeft = Math.min(left + plotWidth - width, Math.max(left, beside));
  const top = y !== null && y < plotTop + 2 + boxHeight + 8 ? plotTop + plotHeight - boxHeight - 2 : plotTop + 2;
  const [first, second] = calloutText(column);

  shapes.push({ kind: 'rect', x: boxLeft, y: top, width, height: boxHeight, corner: 6, fill: palette.surface, stroke: palette.axis });
  shapes.push(label(boxLeft + 8, top + 15, 'start', palette.secondaryInk, first));
  shapes.push(label(boxLeft + 8, top + 30, 'start', palette.ink, second, '500'));
}

/** A disc with a cross, 12 units across, for a cycle whose connection failed. `outline` is the colour behind it. */
function connectionMarker(shapes: Shape[], palette: SoakPalette, x: number, y: number, outline: string): void {
  shapes.push({ kind: 'circle', cx: x, cy: y, r: 6, fill: palette.connectionFailed, stroke: outline, strokeWidth: 1.5 });
  shapes.push({
    kind: 'path',
    d: `M${unit(x - 2.4)} ${unit(y - 2.4)}l4.8 4.8M${unit(x + 2.4)} ${unit(y - 2.4)}l-4.8 4.8`,
    stroke: palette.surface,
    strokeWidth: 1.6,
  });
}

/** A triangle for a cycle whose command failed. The two markers differ in shape, so they can be told apart without their colours. */
function commandMarker(shapes: Shape[], palette: SoakPalette, x: number, y: number, outline: string): void {
  shapes.push({
    kind: 'path',
    d: `M${unit(x)} ${unit(y - 5.8)}L${unit(x + 6.4)} ${unit(y + 5.6)}H${unit(x - 6.4)}Z`,
    fill: palette.commandFailed,
    stroke: outline,
    strokeWidth: 1.5,
  });
}
