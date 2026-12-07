// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import {
  BlueConnectConstants,
  legacyDataLimit,
  parseAdStructures,
  parseManufacturerData,
  type PacketDetails,
} from '@stonygrey/blueconnect';

import { hexBytes } from './advertisementText';
import { localClock, localDate } from './soakCsv';

/**
 * The byte grid of the Raw page and the text that Copy as hex and Share
 * write. The functions work on the bytes in `PacketDetails`; a platform that
 * gives no bytes gives no sections.
 */

/** What a byte is, which sets its colour in the grid. `unused` is a cell after the last byte, up to the legacy limit. */
export type ByteKind = 'head' | 'flags' | 'company' | 'status' | 'version' | 'low' | 'high' | 'uuid' | 'name' | 'other' | 'unused';

export interface ByteCell {
  readonly offset: number;
  /** The two hex digits, or empty for an unused cell. */
  readonly hex: string;
  readonly kind: ByteKind;
}

export interface LegendEntry {
  readonly kind: ByteKind;
  /** The offsets of the bytes, as ranges separated by commas. */
  readonly offsets: string;
  readonly label: string;
}

export interface RawSection {
  readonly key: string;
  readonly title: string;
  readonly right: string;
  /** Rows of 8 cells, each with the offset of its first cell. */
  readonly rows: readonly { offset: number; cells: readonly ByteCell[] }[];
  readonly legend: readonly LegendEntry[];
}

/** The bytes per row of the grid. */
const rowLength = 8;

const manufacturerDataLength = 2 + 2 + 2 * BlueConnectConstants.identityTokenLength;

function hexType(type: number): string {
  return `0x${type.toString(16).padStart(2, '0').toUpperCase()}`;
}

/** Each byte of `bytes` with its kind and legend label. */
function classify(bytes: Uint8Array): { kind: ByteKind; label: string }[] {
  const parsed = parseAdStructures(bytes);
  const out: { kind: ByteKind; label: string }[] = [];
  const head = { kind: 'head' as const, label: 'Length and type' };
  for (const structure of parsed.structures) {
    out.push(head, head);
    const data = structure.data;
    const other = { kind: 'other' as const, label: `Type ${hexType(structure.type)}` };
    switch (structure.type) {
      case 0x01:
        data.forEach(() => out.push({ kind: 'flags', label: 'Flags' }));
        break;
      case 0xff: {
        const company = parseManufacturerData(data);
        if (company === null) {
          data.forEach(() => out.push(other));
          break;
        }
        out.push({ kind: 'company', label: 'Company id' }, { kind: 'company', label: 'Company id' });
        if (company.companyId !== BlueConnectConstants.manufacturerCompanyId || data.length !== manufacturerDataLength) {
          company.payload.forEach(() => out.push(other));
          break;
        }
        out.push({ kind: 'status', label: 'Status' }, { kind: 'version', label: 'Format version' });
        for (let i = 0; i < BlueConnectConstants.identityTokenLength; i++) out.push({ kind: 'low', label: 'Low token' });
        for (let i = 0; i < BlueConnectConstants.identityTokenLength; i++) out.push({ kind: 'high', label: 'High token' });
        break;
      }
      case 0x06:
      case 0x07:
        data.forEach(() => out.push({ kind: 'uuid', label: 'Service UUID' }));
        break;
      case 0x08:
      case 0x09: {
        data.forEach(() => out.push({ kind: 'name', label: 'Local name' }));
        break;
      }
      default:
        data.forEach(() => out.push(other));
    }
  }
  // The bytes of a truncated structure, and any after it, are shown as they are.
  for (let i = parsed.significantLength; i < bytes.length && parsed.truncatedAt !== null; i++) {
    out.push({ kind: 'other', label: 'Truncated' });
  }
  return out;
}

/** Offsets as ranges of consecutive offsets separated by commas, with a single offset for a range of one. */
function ranges(offsets: readonly number[]): string {
  const parts: string[] = [];
  let start = offsets[0];
  let previous = offsets[0];
  for (const offset of [...offsets.slice(1), Number.NaN]) {
    if (offset === previous + 1) {
      previous = offset;
      continue;
    }
    parts.push(start === previous ? `${start}` : `${start}–${previous}`);
    start = offset;
    previous = offset;
  }
  return parts.join(', ');
}

/**
 * One section of the grid. `limit` is the legacy limit of 31 bytes for the
 * advertising data or the scan response, and the cells after the last byte
 * up to it are unused. A joined record has no limit and no unused cells.
 */
export function rawSection(key: string, title: string, bytes: Uint8Array, limit: number | null): RawSection {
  const kinds = classify(bytes);
  const cells: ByteCell[] = kinds.map((k, offset) => ({ offset, hex: hexBytes(bytes.subarray(offset, offset + 1)), kind: k.kind }));
  const labels = kinds.map((k) => k.label);
  if (limit !== null) {
    for (let offset = cells.length; offset < limit; offset++) {
      cells.push({ offset, hex: '', kind: 'unused' });
      labels.push('Unused');
    }
  }
  const rows = [];
  for (let offset = 0; offset < cells.length; offset += rowLength) {
    rows.push({ offset, cells: cells.slice(offset, offset + rowLength) });
  }
  const groups = new Map<string, { kind: ByteKind; label: string; offsets: number[] }>();
  cells.forEach((cell, offset) => {
    const id = `${cell.kind}|${labels[offset]}`;
    const group = groups.get(id) ?? { kind: cell.kind, label: labels[offset], offsets: [] };
    group.offsets.push(offset);
    groups.set(id, group);
  });
  const legend = Array.from(groups.values(), (g) => ({ kind: g.kind, label: g.label, offsets: ranges(g.offsets) }));
  const right = limit === null ? `${bytes.length} bytes` : `${bytes.length} of ${limit} bytes`;
  return { key, title, right, rows, legend };
}

/** The sections of the Raw page: the advertising data and the scan response, or the joined record. */
export function rawSections(details: PacketDetails): RawSection[] {
  if (details.advertisingData !== undefined) {
    const sections = [rawSection('ad', 'Advertising data', details.advertisingData, legacyDataLimit)];
    if (details.scanResponse !== undefined) sections.push(rawSection('sr', 'Scan response', details.scanResponse, legacyDataLimit));
    return sections;
  }
  if (details.joinedRecord !== undefined) return [rawSection('joined', 'Advertising data and scan response', details.joinedRecord, null)];
  return [];
}

/**
 * The text that Copy as hex and Share write: one line for each section, as
 * "Advertising data (25 bytes): 02 01 06 ...". Every line ends with a line feed.
 */
export function rawText(details: PacketDetails): string {
  const line = (title: string, bytes: Uint8Array) => `${title} (${bytes.length} bytes): ${hexBytes(bytes)}\n`;
  if (details.advertisingData !== undefined) {
    return line('Advertising data', details.advertisingData) + (details.scanResponse !== undefined ? line('Scan response', details.scanResponse) : '');
  }
  if (details.joinedRecord !== undefined) return line('Advertising data and scan response', details.joinedRecord);
  return '';
}

/** The name of the shared file, for example `zaffre-advertisement-20261202-163015.txt`, in local time. */
export function rawFileName(ms: number): string {
  return `zaffre-advertisement-${localDate(new Date(ms), '')}-${localClock(ms).replaceAll(':', '')}.txt`;
}
