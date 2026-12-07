// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { RssiColours, RssiHistory } from '../domain/rssiHistory';
import type { Shape } from '../ui/drawing';
import { rssiGraph, rssiSummary } from '../ui/rssiDrawing';
import type { Palette } from '../ui/theme';

const palette: Palette = {
  primary: '#000001',
  onPrimary: '#000002',
  background: '#000003',
  card: '#000004',
  text: '#000005',
  muted: '#000006',
  border: '#000007',
  warning: '#000008',
  error: '#000009',
  success: '#00000a',
  series: ['#100000', '#200000', '#300000', '#400000', '#500000', '#600000', '#700000', '#800000'],
};

/** Times are seconds after `start`. */
const start = Date.UTC(2026, 11, 1, 21, 0, 0);
const at = (seconds: number) => start + seconds * 1000;
const heard = (id: string, dbm: number, seconds: number) => ({ id, dbm, heard: at(seconds) });

function paths(shapes: readonly Shape[]) {
  return shapes.filter((shape): shape is Extract<Shape, { kind: 'path' }> => shape.kind === 'path');
}

describe('rssiGraph', () => {
  test('grey lines are one path, and a coloured line has a disc at its latest reading', () => {
    // The plot is 290 wide from 38 and 140 high from 8, for 60 seconds and
    // for -30 down to -100 dBm. Device c is stronger than the scale and b
    // falls under it, so both are drawn on the plot's edge.
    const history = RssiHistory.empty
      .add(at(0), [heard('a', -30, 0)])
      .add(at(30), [heard('b', -100, 30)])
      .add(at(60), [heard('a', -65, 60), heard('b', -120, 60), heard('c', -20, 60)]);

    const graph = rssiGraph(history, RssiColours.empty.toggle('a'), palette);

    expect(paths(graph.shapes)).toEqual([
      { kind: 'path', d: 'M183 148L328 148M328 8L328 8', stroke: palette.muted, strokeWidth: 1, strokeOpacity: 0.55 },
      { kind: 'path', d: 'M38 8L328 78', stroke: palette.card, strokeWidth: 5 },
      { kind: 'path', d: 'M38 8L328 78', stroke: palette.series[0], strokeWidth: 2 },
    ]);
    expect(graph.shapes.filter((shape) => shape.kind === 'circle')).toEqual([
      { kind: 'circle', cx: 328, cy: 78, r: 5, fill: palette.series[0], stroke: palette.card, strokeWidth: 2 },
    ]);
    expect([graph.width, graph.height]).toEqual([336, 168]);
    expect(rssiSummary(history)).toBe('Signal strength of 3 devices over the last 60 seconds');
  });

  test('a coloured line is drawn after every grey line, in its slot colour', () => {
    const history = RssiHistory.empty.add(at(0), [heard('a', -50, 0), heard('b', -60, 0), heard('c', -70, 0)]);

    const graph = rssiGraph(history, RssiColours.empty.toggle('c').toggle('a'), palette);

    expect(paths(graph.shapes).map((path) => path.stroke)).toEqual([palette.muted, palette.card, palette.series[1], palette.card, palette.series[0]]);
  });

  test('the graph prints the labels of its axes and no device name', () => {
    const history = RssiHistory.empty.add(at(60), [heard('Device 7030', -65, 60)]);

    const texts = rssiGraph(history, RssiColours.empty.toggle('Device 7030'), palette).shapes.flatMap((shape) => (shape.kind === 'text' ? [shape.text] : []));

    expect(texts).toEqual(['-100', '-80', '-60', '-40', '60 s ago', '30 s', 'now']);
  });

  test('the graph of no device has its axes and no line', () => {
    const graph = rssiGraph(RssiHistory.empty, RssiColours.empty, palette);

    expect(paths(graph.shapes)).toHaveLength(0);
    expect(rssiSummary(RssiHistory.empty)).toBe('Signal strength of 0 devices over the last 60 seconds');
  });
});
