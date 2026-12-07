// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { Shape } from '../ui/drawing';
import { filePalette, pageColumns, soakFile, soakPage } from '../ui/soakDrawing';
import { run, runStart } from './soakRun';

type Kind<K extends Shape['kind']> = Extract<Shape, { kind: K }>;

function shapesOf<K extends Shape['kind']>(shapes: readonly Shape[], kind: K): Kind<K>[] {
  return shapes.filter((shape): shape is Kind<K> => shape.kind === kind);
}

function texts(shapes: readonly Shape[]): string[] {
  return shapesOf(shapes, 'text').map((shape) => shape.text);
}

describe('soakPage, over the run', () => {
  test('the line has a gap at a failed connection, and a point with no neighbour is a line of no length', () => {
    const chart = soakPage(run(500, 1000, null, 2000), 'run', filePalette);

    // Four columns on a plot 272 wide from 52: centres at 86, 154, 222 and
    // 290. The axis reaches 2,000 ms over 140 units from 156 up.
    const line = shapesOf(chart.shapes, 'path').find((path) => path.strokeWidth === 2);
    expect(line?.d).toBe('M86 121L154 86M290 16L290 16');
    expect(line?.stroke).toBe(filePalette.line);
    expect(chart.columns).toBe(4);
    expect(chart.caption).toBe('Milliseconds, for each cycle of the run');
    expect(chart.note).toBeNull();
  });

  test('the drawing is 344 by 226 units, and taps are taken over the plot and the strip', () => {
    const chart = soakPage(run(500), 'run', filePalette);

    expect([chart.width, chart.height]).toEqual([344, 226]);
    expect(chart.tapArea).toEqual({ left: 52, top: 16, width: 272, height: 165 });
  });

  test('the axis is labelled from 0 in steps that reach the longest time', () => {
    expect(texts(soakPage(run(601, 1640), 'run', filePalette).shapes).slice(0, 5)).toEqual(['0', '500', '1,000', '1,500', '2,000']);
  });

  test('a failed connection has a disc in the strip and a failed command has a triangle', () => {
    const samples = run(500, null, 812);
    samples[2] = { ...samples[2], result: 'commandFailed' };

    const chart = soakPage(samples, 'run', filePalette);

    // The strip is 20 high from 161, and the legend's markers are at 214.
    const discs = shapesOf(chart.shapes, 'circle').filter((circle) => circle.fill === filePalette.connectionFailed);
    expect(discs.map((disc) => [disc.cx, disc.cy])).toEqual([
      [188, 171],
      [59, 214],
    ]);
    const triangles = shapesOf(chart.shapes, 'path').filter((path) => path.fill === filePalette.commandFailed);
    expect(triangles.map((triangle) => triangle.d.split('L')[0])).toEqual(['M278.7 165.2', 'M189 208.2']);
    expect(texts(chart.shapes)).toEqual(expect.arrayContaining(['Failed', 'Cycle', 'Connection failed', 'Command failed']));
  });

  test('the selected cycle is described beside it', () => {
    const samples = run(500, null, 812);
    samples[2] = { ...samples[2], result: 'commandFailed' };
    const selected = (column: number) => texts(soakPage(samples, 'run', filePalette, column).shapes);

    expect(selected(0)).toEqual(expect.arrayContaining(['Cycle 1 at 21:02:41', '500 ms']));
    expect(selected(1)).toEqual(expect.arrayContaining(['Cycle 2 at 21:02:45', 'connection failed']));
    expect(selected(2)).toEqual(expect.arrayContaining(['Cycle 3 at 21:02:49', '812 ms, command failed']));
    expect(selected(3).some((text) => text.startsWith('Cycle '))).toBe(false);
  });

  test('the selected column has a hairline and a disc on its point', () => {
    const chart = soakPage(run(500, 1000), 'run', filePalette, 1);

    // Two columns: centres at 120 and 256. The axis reaches 1,000 ms.
    expect(shapesOf(chart.shapes, 'line')).toContainEqual({ kind: 'line', x1: 256, y1: 16, x2: 256, y2: 156, stroke: filePalette.secondaryInk });
    expect(shapesOf(chart.shapes, 'circle')).toContainEqual({ kind: 'circle', cx: 256, cy: 16, r: 5, fill: filePalette.line, stroke: filePalette.surface, strokeWidth: 2 });
  });

  test('the callout is at the bottom of the plot when the selected point is under it at the top', () => {
    // The axis of this run reaches 800 ms. The plot is 140 high from 16 and
    // the box is 38 high, 2 inside the plot's edge.
    const samples = run(100, 800);
    const box = (selected: number) => {
      const boxes = shapesOf(soakPage(samples, 'run', filePalette, selected).shapes, 'rect');
      return boxes[boxes.length - 1];
    };

    expect(box(0).y).toBe(18);
    expect(box(1).y).toBe(116);
  });

  test('the callout does not cover the selected point in any column of a run', () => {
    const times = Array.from({ length: 40 }, (_, index) => 100 + ((index * 37) % 23) * 60);
    const samples = run(...times);
    for (let column = 0; column < samples.length; column++) {
      const chart = soakPage(samples, 'run', filePalette, column);
      const boxes = shapesOf(chart.shapes, 'rect');
      const box = boxes[boxes.length - 1];
      const point = shapesOf(chart.shapes, 'circle').find((circle) => circle.r === 5 && circle.fill === filePalette.line)!;
      const inside = point.cx + 5 > box.x && point.cx - 5 < box.x + box.width && point.cy + 5 > box.y && point.cy - 5 < box.y + box.height;
      expect(inside).toBe(false);
      expect(box.x).toBeGreaterThanOrEqual(52);
      expect(box.x + box.width).toBeLessThanOrEqual(324);
    }
  });

  test('a merged graph says so in its caption and describes a column as a range of cycles', () => {
    const samples = run(...Array.from({ length: 300 }, (_, index) => 600 + index));
    samples[299] = { ...samples[299], result: 'commandFailed' };

    const chart = soakPage(samples, 'run', filePalette, pageColumns - 1);

    expect(chart.columns).toBe(pageColumns);
    expect(chart.caption).toBe('Milliseconds, each point the slowest of up to 3 cycles');
    expect(texts(chart.shapes)).toEqual(expect.arrayContaining(['Cycles 299 to 300', 'slowest 899 ms, 1 failed']));
  });

  test('the cycle axis has cycle 1 and round numbers', () => {
    const labels = texts(soakPage(run(...Array.from({ length: 80 }, () => 700)), 'run', filePalette).shapes);

    expect(labels).toEqual(expect.arrayContaining(['1', '20', '40', '60', '80']));
  });
});

describe('soakPage, distribution', () => {
  test('the graph names its band and the cycles it leaves out', () => {
    const chart = soakPage(run(601, 650, 700, null), 'distribution', filePalette);

    expect(chart.columns).toBe(0);
    expect(chart.caption).toBe('Number of cycles in each 10 ms band');
    expect(chart.note).toBe('3 of 4 cycles. A cycle that failed before it connected has no connect time.');
  });

  test('the count is printed on the tallest bar only, and the band edges under the baseline', () => {
    const chart = soakPage(run(601, 650, 699.9, 700, 812, 1640), 'distribution', filePalette);

    // Eleven bands of 100 ms from 600. The tallest bar is 3, and the count
    // axis reaches 4 in steps of 1.
    expect(chart.caption).toBe('Number of cycles in each 100 ms band');
    expect(chart.note).toBeNull();
    expect(shapesOf(chart.shapes, 'path').filter((path) => path.fill === filePalette.line)).toHaveLength(4);
    expect(texts(chart.shapes)).toEqual(['0', '1', '2', '3', '4', '3', '600', '900', '1,200', '1,500']);
    expect(shapesOf(chart.shapes, 'text').filter((text) => text.weight === '500')).toHaveLength(1);
  });

  test('the count is under the top gridline, on a rectangle in the surface colour', () => {
    const chart = soakPage(run(601, 602, 603, 611), 'distribution', filePalette);

    // Three cycles in the first of two bands. The axis reaches 4 over 140
    // units from 156 up, so the bar's top is at 51. The rectangle is 14 high
    // from 1 above the bar, and the text's baseline is 4 above it.
    const behind = shapesOf(chart.shapes, 'rect');
    const count = shapesOf(chart.shapes, 'text').find((text) => text.weight === '500')!;
    expect(behind).toHaveLength(1);
    expect([behind[0].y, behind[0].height, behind[0].fill]).toEqual([36, 14, filePalette.surface]);
    expect([count.text, count.y]).toEqual(['3', 47]);
    expect(count.x).toBeCloseTo(behind[0].x + behind[0].width / 2);
    expect(chart.shapes.indexOf(behind[0])).toBeLessThan(chart.shapes.indexOf(count));
  });

  test('a count wider than the first bar starts at the left edge of the plot', () => {
    // 1,200 cycles in the first of twelve bands, whose bar is 18.7 wide
    // from 54. The plot starts at 52.
    const chart = soakPage(run(...Array.from({ length: 1200 }, () => 1005), 1115), 'distribution', filePalette);

    expect(shapesOf(chart.shapes, 'rect')[0].x).toBeCloseTo(52);
  });

  test('a run with no cycle is drawn as an empty plot in both views', () => {
    expect(soakPage([], 'run', filePalette).columns).toBe(0);
    expect(soakPage([], 'distribution', filePalette).caption).toBe('Number of cycles in each band of connect time');
  });
});

describe('soakFile', () => {
  test('the shared image is a document with fixed colours and the run in its header', () => {
    const file = soakFile('Device <7030>', runStart, run(500, null, 812), 'run');

    const header = [...file.matchAll(/<text [^>]*>([^<]*)<\/text>/g)].map((match) => match[1]).slice(0, 4);
    expect(header).toEqual([
      'Soak test: connect time',
      'Device &lt;7030&gt;, started 2026-12-01 21:02:41',
      '3 cycles, connect time 500 to 812 ms, 1 connection failure, 0 command failures',
      'Milliseconds, for each cycle of the run',
    ]);
    expect(file.startsWith('<?xml version="1.0" encoding="UTF-8"?>\n<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 712 338" width="712" height="338"')).toBe(true);
    expect(file.endsWith('</g></svg>\n')).toBe(true);
    expect(file).toContain(`fill="${filePalette.surface}"`);
    expect(file).toContain(`stroke="${filePalette.line}"`);
    expect(file).not.toContain('Cycle 1 at');
  });

  test('the image of the distribution has the note after the caption', () => {
    const file = soakFile('Device 7030', runStart, run(601, 650, 700, null), 'distribution');

    expect(file).toContain('>Number of cycles in each 10 ms band. 3 of 4 cycles. A cycle that failed before it connected has no connect time.<');
  });

  test('the image of a long run has up to 300 points', () => {
    const file = soakFile('Device 7030', runStart, run(...Array.from({ length: 300 }, (_, index) => 600 + index)), 'run');

    expect(file).toContain('>Milliseconds, for each cycle of the run<');
  });
});
