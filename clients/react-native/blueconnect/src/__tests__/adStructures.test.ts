// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { parseAdvertisedState } from '../abstractions/advertisement';
import { BlueConnectConstants } from '../abstractions/blueConnectOptions';
import { ProductConstants } from '../abstractions/productConstants';
import {
  adStructureEnd,
  formatUuid128,
  parseAdStructures,
  parseManufacturerData,
  splitJoinedRecord,
} from '../core/adStructures';
import { concatBytes } from '../core/bytes';

function hex(text: string): Uint8Array {
  const clean = text.replace(/\s+/g, '');
  return Uint8Array.from({ length: clean.length / 2 }, (_, i) => parseInt(clean.slice(2 * i, 2 * i + 2), 16));
}

// The two bytes of `ProductConstants.manufacturerCompanyId` in the order the
// manufacturer data holds them, low byte first.
const companyIdBytes = Uint8Array.of(
  ProductConstants.manufacturerCompanyId & 0xff,
  ProductConstants.manufacturerCompanyId >> 8
);

// The 16 bytes of `ProductConstants.serviceUuid` in the order an AD structure
// holds them, the last byte of the string first.
const serviceUuidBytes = hex(ProductConstants.serviceUuid.replace(/-/g, '')).reverse();

// The advertising data and scan responses in the layout that a Pixel received
// from kit 2233 on 2026-12-02: flags, manufacturer data with both slots
// pinned, the link service UUID, and in registration mode the serial number.
// The company id and the service UUID are the values of `ProductConstants`.
// The status byte, the format version, and the tokens are the received bytes.
const advertisingData = concatBytes(hex('020106 15FF'), companyIdBytes, hex('63018DB2644A7B1A525900F419D53963C5FE'));
const scanResponse = concatBytes(hex('1107'), serviceUuidBytes);
const registrationScanResponse = concatBytes(scanResponse, hex('050937303330'));

describe('parseAdStructures', () => {
  test('the BlueConnect advertising data is flags and manufacturer data', () => {
    const parsed = parseAdStructures(advertisingData);
    expect(parsed.structures.map((s) => [s.offset, s.type, s.data.length])).toEqual([
      [0, 0x01, 1],
      [3, 0xff, 20],
    ]);
    expect(parsed.structures.map(adStructureEnd)).toEqual([3, 25]);
    expect(parsed.significantLength).toBe(25);
    expect(parsed.truncatedAt).toBeNull();
  });

  test('the 18-byte scan response is the service UUID', () => {
    const parsed = parseAdStructures(scanResponse);
    expect(parsed.structures.map((s) => [s.offset, s.type])).toEqual([[0, 0x07]]);
    expect(formatUuid128(parsed.structures[0].data)).toBe(BlueConnectConstants.linkServiceUuid);
    expect(parsed.significantLength).toBe(18);
  });

  test('the 24-byte scan response adds the complete local name', () => {
    const parsed = parseAdStructures(registrationScanResponse);
    expect(parsed.structures.map((s) => [s.offset, s.type])).toEqual([
      [0, 0x07],
      [18, 0x09],
    ]);
    expect(Array.from(parsed.structures[1].data)).toEqual([0x37, 0x30, 0x33, 0x30]);
    expect(parsed.significantLength).toBe(24);
  });

  test('a zero length byte ends the significant part', () => {
    const padded = concatBytes(advertisingData, new Uint8Array(37));
    const parsed = parseAdStructures(padded);
    expect(parsed.structures).toHaveLength(2);
    expect(parsed.significantLength).toBe(25);
    expect(parsed.truncatedAt).toBeNull();
  });

  test('a structure that runs past the end is not returned', () => {
    const parsed = parseAdStructures(hex('020106 05FF0102'));
    expect(parsed.structures).toHaveLength(1);
    expect(parsed.truncatedAt).toBe(3);
    expect(parsed.significantLength).toBe(3);
  });

  test('empty input has no structures', () => {
    expect(parseAdStructures(new Uint8Array(0))).toEqual({ structures: [], significantLength: 0, truncatedAt: null });
  });
});

describe('splitJoinedRecord', () => {
  const padded = (bytes: Uint8Array) => concatBytes(bytes, new Uint8Array(62 - bytes.length));

  test('the 43-byte record splits at 25', () => {
    const split = splitJoinedRecord(padded(concatBytes(advertisingData, scanResponse)))!;
    expect(split.advertisingData).toEqual(advertisingData);
    expect(split.scanResponse).toEqual(scanResponse);
  });

  test('the 49-byte record of registration mode splits at 25', () => {
    const split = splitJoinedRecord(padded(concatBytes(advertisingData, registrationScanResponse)))!;
    expect(split.advertisingData).toEqual(advertisingData);
    expect(split.scanResponse).toEqual(registrationScanResponse);
  });

  test('the advertising data alone has several boundaries', () => {
    expect(splitJoinedRecord(padded(advertisingData))).toBeNull();
  });

  test('a truncated record is not split', () => {
    expect(splitJoinedRecord(concatBytes(advertisingData, scanResponse.subarray(0, 4)))).toBeNull();
  });
});

describe('status byte and manufacturer data', () => {
  const state = (status: number) => parseAdvertisedState(Uint8Array.of(status, BlueConnectConstants.advertisementFormatVersion))!;

  test('0x22 is model 1 with the high slot pinned', () => {
    expect(state(0x22)).toMatchObject({ status: 0x22, model: 1, reserved: 0, highPinned: true, lowPinned: false, isSecured: true });
  });

  test('0x63 is model 3 with both slots pinned', () => {
    expect(state(0x63)).toMatchObject({ model: 3, reserved: 0, highPinned: true, lowPinned: true });
  });

  test('0x1C sets every reserved bit', () => {
    expect(state(0x1c)).toMatchObject({ model: 0, reserved: 7, highPinned: false, lowPinned: false, isSecured: false });
  });

  test('0x00 states no model and no pinned slot', () => {
    expect(state(0x00)).toMatchObject({ model: 0, reserved: 0, highPinned: false, lowPinned: false, formatVersion: 1 });
  });

  test('the format version is null when the data ends at the status byte', () => {
    expect(parseAdvertisedState(Uint8Array.of(0x22))!.formatVersion).toBeNull();
  });

  test('the company id is little-endian and the tokens follow the format version', () => {
    const data = parseAdStructures(advertisingData).structures[1].data;
    const manufacturer = parseManufacturerData(data)!;
    expect(manufacturer.companyId).toBe(ProductConstants.manufacturerCompanyId);
    const parsed = parseAdvertisedState(manufacturer.payload)!;
    expect(parsed.status).toBe(0x63);
    expect(Array.from(parsed.identityTokens.subarray(0, 4))).toEqual([0x8d, 0xb2, 0x64, 0x4a]);
    expect(parseManufacturerData(Uint8Array.of(0x59, 0x00))!.companyId).toBe(0x0059);
    expect(parseManufacturerData(Uint8Array.of(0x59))).toBeNull();
  });
});
