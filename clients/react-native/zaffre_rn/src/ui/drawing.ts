// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/**
 * One element of a graph, in units from the top left corner of its
 * `Drawing`. A `line` is 1 unit wide. A `path` with `strokeWidth` has round
 * joins and caps, so a sub-path of no length is drawn as a dot. The `y` of a
 * `text` is its baseline, and `anchor` says which end of the text is at `x`.
 */
export type Shape =
  | { readonly kind: 'line'; readonly x1: number; readonly y1: number; readonly x2: number; readonly y2: number; readonly stroke: string }
  | {
      readonly kind: 'path';
      readonly d: string;
      readonly fill?: string;
      readonly stroke?: string;
      readonly strokeWidth?: number;
      readonly strokeOpacity?: number;
    }
  | {
      readonly kind: 'rect';
      readonly x: number;
      readonly y: number;
      readonly width: number;
      readonly height: number;
      readonly corner: number;
      readonly fill: string;
      readonly stroke?: string;
    }
  | { readonly kind: 'circle'; readonly cx: number; readonly cy: number; readonly r: number; readonly fill: string; readonly stroke?: string; readonly strokeWidth?: number }
  | {
      readonly kind: 'text';
      readonly x: number;
      readonly y: number;
      readonly anchor: 'start' | 'middle' | 'end';
      readonly fill: string;
      readonly text: string;
      readonly size: number;
      readonly weight: '400' | '500';
    };

/**
 * A graph as a list of shapes, drawn in order, on an area `width` by
 * `height` units. The Soak test page and the device list page build one and
 * give it to `DrawingView`. The shared image of a soak run is the same list
 * written as SVG text by `svgElements`, so a graph has one layout for the
 * screen and for the file.
 */
export interface Drawing {
  readonly width: number;
  readonly height: number;
  readonly shapes: readonly Shape[];
}

/** A coordinate with one decimal at most, as path data and SVG attributes carry it. */
export function unit(value: number): string {
  return String(Math.round(value * 10) / 10);
}

function escaped(text: string): string {
  return text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&apos;');
}

/** The shapes as SVG elements, without the `svg` element around them. */
export function svgElements(shapes: readonly Shape[]): string {
  let text = '';
  for (const shape of shapes) {
    switch (shape.kind) {
      case 'line':
        text += `<line x1="${unit(shape.x1)}" y1="${unit(shape.y1)}" x2="${unit(shape.x2)}" y2="${unit(shape.y2)}" stroke="${shape.stroke}" stroke-width="1"/>`;
        break;
      case 'path': {
        const stroke =
          shape.stroke === undefined
            ? ''
            : ` stroke="${shape.stroke}" stroke-width="${unit(shape.strokeWidth ?? 1)}" stroke-linejoin="round" stroke-linecap="round"` +
              (shape.strokeOpacity === undefined ? '' : ` stroke-opacity="${shape.strokeOpacity}"`);
        text += `<path d="${shape.d}" fill="${shape.fill ?? 'none'}"${stroke}/>`;
        break;
      }
      case 'rect': {
        const stroke = shape.stroke === undefined ? '' : ` stroke="${shape.stroke}" stroke-width="1"`;
        text += `<rect x="${unit(shape.x)}" y="${unit(shape.y)}" width="${unit(shape.width)}" height="${unit(shape.height)}" rx="${unit(shape.corner)}" fill="${shape.fill}"${stroke}/>`;
        break;
      }
      case 'circle': {
        const stroke = shape.stroke === undefined ? '' : ` stroke="${shape.stroke}" stroke-width="${unit(shape.strokeWidth ?? 1)}"`;
        text += `<circle cx="${unit(shape.cx)}" cy="${unit(shape.cy)}" r="${unit(shape.r)}" fill="${shape.fill}"${stroke}/>`;
        break;
      }
      case 'text':
        text += `<text x="${unit(shape.x)}" y="${unit(shape.y)}" text-anchor="${shape.anchor}" font-size="${shape.size}" font-weight="${shape.weight}" fill="${shape.fill}">${escaped(shape.text)}</text>`;
        break;
    }
  }
  return text;
}
