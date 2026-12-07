// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { ProductConstants, concatBytes, type Advertisement, type PacketDetails } from '@stonygrey/blueconnect';

import { rawFileName, rawSections, rawText } from '../domain/advertisementBytes';
import {
  durationText,
  fieldSections,
  groupedCount,
  identityRows,
  receptionRows,
  selectedRows,
} from '../domain/advertisementText';

// The library's index loads Torann, whose native module exists only on a device.
jest.mock('@stonygrey/torann', () => ({ NoiseProtocol: { parse: jest.fn() }, TorannError: class extends Error {} }));

function hex(text: string): Uint8Array {
  const clean = text.replace(/\s+/g, '');
  return Uint8Array.from({ length: clean.length / 2 }, (_, i) => parseInt(clean.slice(2 * i, 2 * i + 2), 16));
}

/** The bytes as upper-case hex pairs with a space between them. */
function spaced(bytes: Uint8Array): string {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');
}

// The two bytes of `ProductConstants.manufacturerCompanyId` in the order the
// manufacturer data holds them, low byte first.
const companyIdBytes = Uint8Array.of(
  ProductConstants.manufacturerCompanyId & 0xff,
  ProductConstants.manufacturerCompanyId >> 8
);

// The text that the manufacturer data card shows for the product's company id.
const companyIdText = `0x${ProductConstants.manufacturerCompanyId.toString(16).padStart(4, '0').toUpperCase()}`;

// The 16 bytes of `ProductConstants.serviceUuid` in the order an AD structure
// holds them, the last byte of the string first.
const serviceUuidBytes = hex(ProductConstants.serviceUuid.replace(/-/g, '')).reverse();

// The text after the code of model 1, which the status byte 0x22 carries: a
// comma and the name that `ProductConstants.models` lists for code 1, or
// nothing when the table lists no name for that code.
const modelOneName: string | undefined = ProductConstants.models[1];
const modelOneSuffix = modelOneName === undefined ? '' : `, ${modelOneName}`;

// Kit 7030 with the high slot pinned, in registration mode, in the layout a
// Pixel reports. The company id and the service UUID are the values of
// `ProductConstants`.
const advertisingData = concatBytes(hex('020106 15FF'), companyIdBytes, hex('22019C4E07D251A83FE60B77C15D28E4901A'));
const scanResponse = concatBytes(hex('1107'), serviceUuidBytes, hex('050937303330'));
const now = 1_000_000_000;

function advertisement(details: PacketDetails, overrides: Partial<Advertisement> = {}): Advertisement {
  return {
    id: 'AEFFF50F7461F6BC',
    platformId: '5C:3A:91:E2:0B:47',
    localName: `${ProductConstants.deviceName} 7030`,
    isConnectable: true,
    isSecured: true,
    model: 1,
    identityTokens: advertisingData.slice(9, 25),
    rssi: { valueDbm: -56, minDbm: -71, maxDbm: -49 },
    timestamp: now - 100,
    status: 0x22,
    formatVersion: 1,
    packetCount: 1284,
    firstSeen: now - 134_000,
    addressSince: now - 134_000,
    addressesSeen: 4,
    interval: 105,
    lowTokenMatches: false,
    highTokenMatches: true,
    details,
    ...overrides,
  };
}

const android = advertisement({ isLegacy: true, advertisingData, scanResponse });

describe('advertisement text', () => {
  test('durations and counts', () => {
    expect(durationText(14_900)).toBe('14 s');
    expect(durationText(134_000)).toBe('2 min 14 s');
    expect(durationText(3_780_000)).toBe('1 h 3 min');
    expect(groupedCount(1284)).toBe('1,284');
    expect(groupedCount(999)).toBe('999');
    expect(groupedCount(1_234_567)).toBe('1,234,567');
  });

  test('the selected row on Android', () => {
    expect(selectedRows(android, now, false).map((r) => [r.label, r.value, r.detail])).toEqual([
      ['Address', '5C:3A:91:E2:0B:47', undefined],
      ['Address age', '2 min 14 s', undefined],
      ['Recognized by', 'High', undefined],
      ['Model', `1${modelOneSuffix}`, undefined],
      ['Slots pinned', 'High', undefined],
      ['Registration mode', 'On', undefined],
      ['Packet', 'ADV_IND, connectable', undefined],
      ['Interval', '105 ms', undefined],
      ['RSSI', '-56 dBm (-71 to -49)', undefined],
    ]);
  });

  test('the selected row on iOS has an identifier and no PDU type', () => {
    const ios = advertisement(
      { manufacturerData: advertisingData.slice(5, 25), addressType: 'random' },
      { localName: `${ProductConstants.deviceName}`, model: 0, status: 0x03, interval: null, lowTokenMatches: true }
    );
    const rows = selectedRows(ios, now, true);
    expect(rows.slice(0, 2).map((r) => [r.label, r.value])).toEqual([
      ['Identifier', '5C:3A:91:E2:0B:47'],
      ['Identifier age', '2 min 14 s'],
    ]);
    expect(rows.find((r) => r.key === 'recognized')?.value).toBe('High, low');
    expect(rows.find((r) => r.key === 'model')?.value).toBe('0');
    expect(rows.find((r) => r.key === 'slots')?.value).toBe('High, low');
    expect(rows.find((r) => r.key === 'registration')?.value).toBe('Off');
    expect(rows.find((r) => r.key === 'packet')?.value).toBe('connectable');
    expect(rows.find((r) => r.key === 'interval')).toBeUndefined();
  });

  test('the selected row omits the status rows before any manufacturer data', () => {
    const rows = selectedRows(advertisement({}, { status: null, highTokenMatches: false }), now, false);
    expect(rows.map((r) => r.key)).not.toContain('model');
    expect(rows.map((r) => r.key)).not.toContain('slots');
    expect(rows.find((r) => r.key === 'recognized')?.value).toBe('None');
  });

  test('reception on Android', () => {
    expect(receptionRows(android, now).map((r) => [r.label, r.value])).toEqual([
      ['RSSI', '-56 dBm (-71 to -49)'],
      ['Interval', '105 ms'],
      ['Packets', '1,284 in 2 min 14 s'],
      ['Last packet', '0.1 s'],
      ['PDU type', 'ADV_IND, legacy'],
      ['Connectable', 'Yes'],
      ['TX power', 'None'],
    ]);
    expect(receptionRows(android, now).every((r) => r.detail === undefined)).toBe(true);
  });

  test('reception without bytes omits the PDU type and TX power', () => {
    const rows = receptionRows(advertisement({}), now);
    expect(rows.map((r) => r.key)).toEqual(['rssi', 'interval', 'packets', 'last', 'connectable']);
    expect(receptionRows(advertisement({ advertisedTxPower: -4 }), now).find((r) => r.key === 'tx')?.value).toBe('-4 dBm');
  });

  test('identity on Android and iOS', () => {
    expect(identityRows(android, now, false).map((r) => [r.label, r.value])).toEqual([
      ['Device id', 'AEFFF50F7461F6BC'],
      ['Recognized by', 'High'],
      ['Address', '5C:3A:91:E2:0B:47'],
      ['Address age', '2 min 14 s'],
      ['Addresses seen', '4'],
    ]);
    expect(identityRows(android, now, false).every((r) => r.detail === undefined)).toBe(true);
    const ios = identityRows(advertisement({}, { highTokenMatches: false }), now, true);
    expect(ios.map((r) => r.label)).toEqual(['Device id', 'Recognized by', 'Identifier', 'Identifier age', 'Identifiers seen']);
  });

  test('the address type is decoded from the top two bits only when the platform reports a random address', () => {
    const typeOf = (platformId: string, details: PacketDetails) => {
      const device = advertisement(details, { platformId });
      const identity = identityRows(device, now, false).find((r) => r.key === 'address-type')?.value;
      expect(selectedRows(device, now, false).find((r) => r.key === 'address-type')?.value).toBe(identity);
      return identity;
    };
    expect(typeOf('5C:3A:91:E2:0B:47', { addressType: 'random' })).toBe('Resolvable private');
    expect(typeOf('1C:3A:91:E2:0B:47', { addressType: 'random' })).toBe('Non-resolvable private');
    expect(typeOf('9C:3A:91:E2:0B:47', { addressType: 'random' })).toBe('Reserved');
    expect(typeOf('DC:3A:91:E2:0B:47', { addressType: 'random' })).toBe('Static random');
    expect(typeOf('DC:3A:91:E2:0B:47', { addressType: 'public' })).toBe('Public');
    expect(typeOf('DC:3A:91:E2:0B:47', {})).toBeUndefined();
    const rows = selectedRows(advertisement({ addressType: 'random' }), now, false);
    expect(rows.slice(0, 3).map((r) => [r.label, r.value, r.detail])).toEqual([
      ['Address', '5C:3A:91:E2:0B:47', undefined],
      ['Address type', 'Resolvable private', undefined],
      ['Address age', '2 min 14 s', undefined],
    ]);
    expect(identityRows(advertisement({ addressType: 'random' }), now, true).map((r) => r.key)).not.toContain('address-type');
  });

  test('the advertising data and scan response cards', () => {
    const [ad, sr] = fieldSections(android, false);
    expect([ad.title, ad.right, sr.title, sr.right]).toEqual(['Advertising data', '25 of 31 bytes', 'Scan response', '24 of 31 bytes']);
    expect(ad.cards.map((c) => [c.title, c.right])).toEqual([
      ['Flags', 'type 0x01, bytes 0–2'],
      ['Manufacturer data', 'type 0xFF, bytes 3–24'],
    ]);
    expect(ad.cards[0].body).toEqual({
      kind: 'flags',
      value: '0x06',
      lines: ['Bit 1: LE General Discoverable', 'Bit 2: BR/EDR not supported'],
    });
    const manufacturer = ad.cards[1].body;
    if (manufacturer.kind !== 'blueconnect') throw new Error(manufacturer.kind);
    expect(manufacturer.company).toEqual({ value: companyIdText, range: 'bytes 5–6' });
    expect(manufacturer.status).toMatchObject({ value: '0x22', range: 'byte 7' });
    expect(manufacturer.status.lines.map((l) => `${l.label}: ${l.value}`)).toEqual([
      `Bits 7–5: Model 1${modelOneSuffix}`,
      'Bits 4–2: Reserved, 0',
      'Bit 1: High pinned',
      'Bit 0: Low empty',
    ]);
    expect(manufacturer.version).toEqual({ value: '1', range: 'byte 8' });
    expect(manufacturer.tokens).toEqual([
      {
        title: 'Low-slot token',
        range: 'bytes 9–16',
        nonce: '9C 4E 07 D2',
        tag: '51 A8 3F E6',
        matched: false,
        verdict: 'No match',
      },
      {
        title: 'High-slot token',
        range: 'bytes 17–24',
        nonce: '0B 77 C1 5D',
        tag: '28 E4 90 1A',
        matched: true,
        verdict: 'Match',
      },
    ]);
    expect(sr.cards.map((c) => [c.title, c.right])).toEqual([
      ['128-bit service UUIDs', 'type 0x07, bytes 0–17'],
      ['Complete local name', 'type 0x09, bytes 18–23'],
    ]);
    expect(sr.cards[0].body).toEqual({ kind: 'uuids', uuids: [ProductConstants.serviceUuid] });
    expect(sr.cards[1].body).toEqual({ kind: 'text', text: '7030', mono: false });
  });

  test('a pinned slot whose tag does not match, another company, and an unknown type', () => {
    const other = advertisement(
      { isLegacy: true, advertisingData: concatBytes(advertisingData.subarray(3), hex('05FF5900AABB 03161234')) },
      { highTokenMatches: false }
    );
    const [ad] = fieldSections(other, false);
    const body = ad.cards[0].body;
    if (body.kind !== 'blueconnect') throw new Error(body.kind);
    expect(body.tokens[1].verdict).toBe('No match');
    expect(ad.cards[1].body).toEqual({ kind: 'manufacturer', company: { value: '0x0059', range: 'bytes 24–25' }, rest: 'AA BB' });
    expect(ad.cards[2]).toMatchObject({ title: 'Type 0x16', right: 'type 0x16, bytes 28–31', body: { kind: 'text', text: '12 34' } });
  });

  test('a joined record is one section', () => {
    const joined = advertisement({ isLegacy: true, joinedRecord: advertisingData });
    const sections = fieldSections(joined, false);
    expect(sections).toHaveLength(1);
    expect(sections[0]).toMatchObject({ title: 'Advertising data and scan response', right: '25 bytes' });
  });

  test('iOS shows the parsed fields without offsets', () => {
    const ios = advertisement({
      manufacturerData: advertisingData.slice(5, 25),
      serviceUuids: [ProductConstants.serviceUuid],
    });
    const [section] = fieldSections(ios, true);
    expect(section).toEqual(expect.objectContaining({ title: 'Advertised fields', right: null }));
    expect(Object.keys(section)).not.toContain('note');
    expect(section.cards.map((c) => [c.title, c.right])).toEqual([
      ['Manufacturer data', null],
      ['Service UUIDs', null],
      ['Local name', null],
    ]);
    const body = section.cards[0].body;
    if (body.kind !== 'blueconnect') throw new Error(body.kind);
    expect(body.company.range).toBeNull();
    expect(body.tokens[1].matched).toBe(true);
  });
});

describe('advertisement bytes', () => {
  test('the advertising data grid, legend, and unused cells', () => {
    const [ad, sr] = rawSections(android.details);
    expect(ad.right).toBe('25 of 31 bytes');
    expect(ad.rows.map((r) => r.offset)).toEqual([0, 8, 16, 24]);
    expect(ad.rows[0].cells.map((c) => c.kind)).toEqual(['head', 'head', 'flags', 'head', 'head', 'company', 'company', 'status']);
    expect(ad.rows[3].cells.map((c) => [c.hex, c.kind])).toEqual([
      ['1A', 'high'],
      ['', 'unused'],
      ['', 'unused'],
      ['', 'unused'],
      ['', 'unused'],
      ['', 'unused'],
      ['', 'unused'],
    ]);
    expect(ad.legend.map((e) => `${e.offsets} ${e.label}`)).toEqual([
      '0–1, 3–4 Length and type',
      '2 Flags',
      '5–6 Company id',
      '7 Status',
      '8 Format version',
      '9–16 Low token',
      '17–24 High token',
      '25–30 Unused',
    ]);
    expect(sr.legend.map((e) => `${e.offsets} ${e.label}`)).toEqual([
      '0–1, 18–19 Length and type',
      '2–17 Service UUID',
      '20–23 Local name',
      '24–30 Unused',
    ]);
  });

  test('a joined record draws no unused cells', () => {
    const [joined] = rawSections({ joinedRecord: advertisingData });
    expect(joined.right).toBe('25 bytes');
    expect(joined.rows.flatMap((r) => r.cells)).toHaveLength(25);
    expect(joined.legend.map((e) => e.label)).not.toContain('Unused');
  });

  test('the copied text and the file name', () => {
    expect(rawText(android.details)).toBe(
      `Advertising data (25 bytes): 02 01 06 15 FF ${spaced(companyIdBytes)} 22 01 9C 4E 07 D2 51 A8 3F E6 0B 77 C1 5D 28 E4 90 1A\n` +
        `Scan response (24 bytes): 11 07 ${spaced(serviceUuidBytes)} 05 09 37 30 33 30\n`
    );
    expect(rawText({ joinedRecord: Uint8Array.of(2, 1, 6) })).toBe('Advertising data and scan response (3 bytes): 02 01 06\n');
    expect(rawFileName(new Date(2026, 11, 2, 16, 30, 15).getTime())).toBe('zaffre-advertisement-20261202-163015.txt');
  });
});
