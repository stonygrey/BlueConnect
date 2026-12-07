// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/**
 * The most bytes the advertising data or the scan response of a legacy
 * advertising PDU can hold.
 */
export const legacyDataLimit = 31;

/** One AD structure: a length byte, a type byte, and `length - 1` data bytes. */
export interface AdStructure {
  /** The index of the length byte in the parsed bytes. */
  readonly offset: number;
  /** The AD type, the byte after the length byte. */
  readonly type: number;
  /** The bytes after the type byte. */
  readonly data: Uint8Array;
}

/** The structures of an advertising data or scan response field, and where the walk stopped. */
export interface AdParse {
  readonly structures: readonly AdStructure[];
  /** The offset where the walk stopped: the end of the last whole structure. */
  readonly significantLength: number;
  /** The offset of a structure whose length runs past the end of the input; null when there is none. */
  readonly truncatedAt: number | null;
}

/** The index after the last byte of `structure`. */
export function adStructureEnd(structure: AdStructure): number {
  return structure.offset + 2 + structure.data.length;
}

/**
 * Walks the AD structures of `bytes` from offset 0. A length byte of 0 ends
 * the significant part, and the rest is zero padding (Core specification
 * Vol 3 Part C section 11). A structure whose length runs past the end of the
 * input is not returned, and its offset is `truncatedAt`.
 */
export function parseAdStructures(bytes: Uint8Array): AdParse {
  const structures: AdStructure[] = [];
  let offset = 0;
  while (offset < bytes.length) {
    const length = bytes[offset];
    if (length === 0) break;
    const end = offset + 1 + length;
    if (end > bytes.length) return { structures, significantLength: offset, truncatedAt: offset };
    structures.push({ offset, type: bytes[offset + 1], data: bytes.slice(offset + 2, end) });
    offset = end;
  }
  return { structures, significantLength: offset, truncatedAt: null };
}

/** The advertising data and the scan response of one legacy packet. */
export interface SplitRecord {
  readonly advertisingData: Uint8Array;
  readonly scanResponse: Uint8Array;
}

/**
 * Splits a record that holds the advertising data followed directly by the
 * scan response, as Android's `ScanRecord.getBytes()` does, without marking
 * the boundary. The boundary is at offset 0 or at the end of a structure, and
 * neither part can be longer than `legacyDataLimit`. Returns the two parts
 * when exactly one boundary meets that rule, and null when none or several
 * do, or when a structure is truncated. Only a legacy packet has the limit,
 * so the caller passes only the record of a legacy packet.
 */
export function splitJoinedRecord(bytes: Uint8Array): SplitRecord | null {
  const parsed = parseAdStructures(bytes);
  if (parsed.truncatedAt !== null) return null;
  const length = parsed.significantLength;
  const candidates = [0, ...parsed.structures.map(adStructureEnd)].filter(
    (boundary) => boundary <= legacyDataLimit && length - boundary <= legacyDataLimit
  );
  if (candidates.length !== 1) return null;
  const boundary = candidates[0];
  return { advertisingData: bytes.slice(0, boundary), scanResponse: bytes.slice(boundary, length) };
}

/** The data of a Manufacturer Specific Data structure (AD type 0xFF): the company id and the bytes after it. */
export interface ManufacturerData {
  readonly companyId: number;
  readonly payload: Uint8Array;
}

/** Reads the little-endian company id from the first two bytes. Returns null when there are fewer than two. */
export function parseManufacturerData(data: Uint8Array): ManufacturerData | null {
  if (data.length < 2) return null;
  return { companyId: data[0] | (data[1] << 8), payload: data.slice(2) };
}

/**
 * A 128-bit UUID from the 16 little-endian bytes of an AD structure, as
 * upper-case hex in the 8-4-4-4-12 form, for example
 * `2B200001-465F-4625-94D8-37EC5C99BFB3`.
 */
export function formatUuid128(bytes: Uint8Array): string {
  const hex = Array.from(bytes)
    .reverse()
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('')
    .toUpperCase();
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20, 32)}`;
}
