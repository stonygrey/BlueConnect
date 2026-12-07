// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import {
  BlueConnectConstants,
  adStructureEnd,
  formatUuid128,
  legacyDataLimit,
  parseAdStructures,
  parseAdvertisedState,
  parseManufacturerData,
  utf8Decode,
  type AdStructure,
  type AdvertisedState,
  type Advertisement,
} from '@stonygrey/blueconnect';

import { modelName } from './deviceModels';

/**
 * The text of the expanded device row and of the Advertisement page, built
 * from an `Advertisement`. The functions return rows and cards and leave the
 * drawing to the screens. A row or card is returned only for what the
 * platform reported; nothing is returned for a field the platform does not
 * report. `apple` is true on iOS, where the platform gives an identifier in
 * place of the address and parsed fields in place of the bytes.
 */

/** One label and value line. `detail` is the smaller line under the value. */
export interface InfoRow {
  readonly key: string;
  readonly label: string;
  readonly value: string;
  readonly detail?: string;
  readonly mono?: boolean;
}

/** A range of bytes within a section, as "bytes" and the first and last offsets, or "byte" and the offset for one byte. */
export function byteRange(first: number, last: number): string {
  return first === last ? `byte ${first}` : `bytes ${first}–${last}`;
}

/** Bytes as upper-case hex pairs separated by spaces. */
export function hexBytes(bytes: Uint8Array): string {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');
}

function hexByte(value: number): string {
  return `0x${value.toString(16).padStart(2, '0').toUpperCase()}`;
}

/** A duration as "14 s", "2 min 14 s", or "1 h 3 min". */
export function durationText(ms: number): string {
  const seconds = Math.max(0, Math.floor(ms / 1000));
  if (seconds < 60) return `${seconds} s`;
  const minutes = Math.floor(seconds / 60);
  if (minutes < 60) return `${minutes} min ${seconds % 60} s`;
  return `${Math.floor(minutes / 60)} h ${minutes % 60} min`;
}

/**
 * A count with a comma between each group of three digits. No `Intl`
 * formatter is used, so the text does not depend on the phone's region.
 */
export function groupedCount(count: number): string {
  return String(count).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

/** The two slots as "High", "Low", "High, low", or "None". */
function slotsText(high: boolean, low: boolean): string {
  const slots = [high ? 'High' : null, low ? (high ? 'low' : 'Low') : null].filter((s): s is string => s !== null);
  return slots.length === 0 ? 'None' : slots.join(', ');
}

/** The slots whose identity token matches a registration of this app. */
export function recognizedText(advertisement: Advertisement): string {
  return slotsText(advertisement.highTokenMatches, advertisement.lowTokenMatches);
}

/** The model code and the kit's name from `deviceModels`: "1, nRF52840". */
export function modelText(code: number): string {
  const name = modelName(code);
  return name === null ? String(code) : `${code}, ${name}`;
}

export function slotsPinnedText(state: AdvertisedState): string {
  return slotsText(state.highPinned, state.lowPinned);
}

/** The serial number the device advertises as its local name, or null when it advertises no name. */
export function advertisedSerial(localName: string): string | null {
  const product = BlueConnectConstants.anonymousDeviceName;
  if (localName === product) return null;
  return localName.startsWith(`${product} `) ? localName.slice(product.length + 1) : localName;
}

/** "On" when the device advertises a serial number as its local name, which it does in registration mode only. */
export function registrationModeText(localName: string): string {
  return advertisedSerial(localName) === null ? 'Off' : 'On';
}

export function phyName(phy: number | undefined): string | null {
  if (phy === 1) return 'LE 1M';
  if (phy === 2) return 'LE 2M';
  if (phy === 3) return 'LE Coded';
  return null;
}

/**
 * The legacy PDU type: the one the platform reports, or one derived from the
 * legacy and connectable flags. A connectable legacy packet is taken to be
 * ADV_IND. A packet that is not connectable is ADV_SCAN_IND when a scan
 * response arrived, and ADV_NONCONN_IND when the record holds none. Null for
 * an extended packet, when the platform reports neither, and when a
 * joined record leaves the scan response unknown.
 */
export function pduTypeName(advertisement: Advertisement): string | null {
  const details = advertisement.details;
  if (details.pduType !== undefined) return details.pduType;
  if (details.isLegacy !== true) return null;
  if (advertisement.isConnectable) return 'ADV_IND';
  if (details.scanResponse === undefined) return null;
  return details.scanResponse.length > 0 ? 'ADV_SCAN_IND' : 'ADV_NONCONN_IND';
}

/** The decoded status byte, or null before a packet with the manufacturer data. */
function statusOf(advertisement: Advertisement): AdvertisedState | null {
  return advertisement.status === null ? null : parseAdvertisedState(Uint8Array.of(advertisement.status));
}

/**
 * The address type, or null where the platform does not report it. The top
 * two bits of the most significant address byte are decoded only when the
 * platform reports a random address, because the bits of a public address
 * carry no type: 00 non-resolvable private, 01 resolvable private, 10
 * reserved, 11 static random.
 */
export function addressTypeText(advertisement: Advertisement): string | null {
  const type = advertisement.details.addressType;
  if (type === 'public') return 'Public';
  if (type !== 'random') return null;
  const top = parseInt(advertisement.platformId.slice(0, 2), 16) >> 6;
  return ['Non-resolvable private', 'Resolvable private', 'Reserved', 'Static random'][top];
}

/** The address or identifier, its type where the platform reports it, and its age. */
function addressRows(advertisement: Advertisement, now: number, apple: boolean): InfoRow[] {
  const word = apple ? 'Identifier' : 'Address';
  const rows: InfoRow[] = [{ key: 'address', label: word, value: advertisement.platformId, mono: true }];
  const type = apple ? null : addressTypeText(advertisement);
  if (type !== null) rows.push({ key: 'address-type', label: 'Address type', value: type });
  rows.push({ key: 'address-age', label: `${word} age`, value: durationText(now - advertisement.addressSince) });
  return rows;
}

function rssiText(advertisement: Advertisement): string {
  const rssi = advertisement.rssi;
  return `${rssi.valueDbm} dBm (${rssi.minDbm} to ${rssi.maxDbm})`;
}

/** The lines of the selected row in the device list, in order. */
export function selectedRows(advertisement: Advertisement, now: number, apple: boolean): InfoRow[] {
  const rows = addressRows(advertisement, now, apple);
  rows.push({ key: 'recognized', label: 'Recognized by', value: recognizedText(advertisement) });
  const state = statusOf(advertisement);
  if (state !== null) {
    rows.push({ key: 'model', label: 'Model', value: modelText(state.model) });
    rows.push({ key: 'slots', label: 'Slots pinned', value: slotsPinnedText(state) });
  }
  rows.push({ key: 'registration', label: 'Registration mode', value: registrationModeText(advertisement.localName) });
  const packet = [
    pduTypeName(advertisement),
    advertisement.isConnectable ? 'connectable' : 'not connectable',
    phyName(advertisement.details.primaryPhy),
  ].filter((part): part is string => part !== null);
  rows.push({ key: 'packet', label: 'Packet', value: packet.join(', ') });
  if (advertisement.interval !== null) {
    rows.push({ key: 'interval', label: 'Interval', value: `${Math.round(advertisement.interval)} ms` });
  }
  rows.push({ key: 'rssi', label: 'RSSI', value: rssiText(advertisement) });
  return rows;
}

/** True when the platform gave the received bytes, which the Raw page shows. */
export function hasBytes(advertisement: Advertisement): boolean {
  const details = advertisement.details;
  return details.advertisingData !== undefined || details.joinedRecord !== undefined;
}

/** The bytes the platform gave, in the order received. */
function allBytes(advertisement: Advertisement): Uint8Array[] {
  const { advertisingData, scanResponse, joinedRecord } = advertisement.details;
  return [advertisingData, scanResponse, joinedRecord].filter((b): b is Uint8Array => b !== undefined);
}

/**
 * The TX power: the controller's value where the platform reports it, else the
 * TX Power Level field. "None" when the bytes show no such field.
 */
function txPowerText(advertisement: Advertisement): string | null {
  const details = advertisement.details;
  if (details.txPower !== undefined) return details.txPower === 127 ? 'None' : `${details.txPower} dBm`;
  if (details.advertisedTxPower !== undefined) return `${details.advertisedTxPower} dBm`;
  if (!hasBytes(advertisement)) return null;
  for (const bytes of allBytes(advertisement)) {
    const field = parseAdStructures(bytes).structures.find((s) => s.type === 0x0a && s.data.length === 1);
    if (field) return `${(field.data[0] << 24) >> 24} dBm`;
  }
  return 'None';
}

/** The Reception section of the Advertisement page. */
export function receptionRows(advertisement: Advertisement, now: number): InfoRow[] {
  const details = advertisement.details;
  const rows: InfoRow[] = [{ key: 'rssi', label: 'RSSI', value: rssiText(advertisement) }];
  if (advertisement.interval !== null) {
    rows.push({ key: 'interval', label: 'Interval', value: `${Math.round(advertisement.interval)} ms` });
  }
  rows.push({
    key: 'packets',
    label: 'Packets',
    value: `${groupedCount(advertisement.packetCount)} in ${durationText(now - advertisement.firstSeen)}`,
  });
  rows.push({ key: 'last', label: 'Last packet', value: `${(Math.max(0, now - advertisement.timestamp) / 1000).toFixed(1)} s` });
  if (details.isLegacy === false) {
    rows.push({ key: 'pdu', label: 'PDU type', value: 'Extended advertising' });
  } else {
    const pdu = pduTypeName(advertisement);
    if (pdu !== null) rows.push({ key: 'pdu', label: 'PDU type', value: details.isLegacy ? `${pdu}, legacy` : pdu });
  }
  rows.push({ key: 'connectable', label: 'Connectable', value: advertisement.isConnectable ? 'Yes' : 'No' });
  const primary = phyName(details.primaryPhy);
  if (primary !== null) {
    const secondary = details.isLegacy === false ? phyName(details.secondaryPhy) : null;
    rows.push({ key: 'phy', label: 'PHY', value: secondary === null ? primary : `${primary}, secondary ${secondary}` });
  }
  const tx = txPowerText(advertisement);
  if (tx !== null) rows.push({ key: 'tx', label: 'TX power', value: tx });
  return rows;
}

/** The Identity section of the Advertisement page. */
export function identityRows(advertisement: Advertisement, now: number, apple: boolean): InfoRow[] {
  const rows: InfoRow[] = [
    { key: 'device-id', label: 'Device id', value: advertisement.id, mono: true },
    { key: 'recognized', label: 'Recognized by', value: recognizedText(advertisement) },
    ...addressRows(advertisement, now, apple),
  ];
  rows.push({ key: 'addresses', label: apple ? 'Identifiers seen' : 'Addresses seen', value: String(advertisement.addressesSeen) });
  return rows;
}

/** A value with its byte range in the section; `range` is null where the platform gives no offsets. */
export interface Part {
  readonly value: string;
  readonly range: string | null;
}

export interface TokenPart {
  readonly title: string;
  readonly range: string | null;
  readonly nonce: string;
  readonly tag: string;
  /** True when one of this app's identity keys verifies the tag. */
  readonly matched: boolean;
  /** "Match" or "No match". */
  readonly verdict: string;
}

/** The body of one card of the Advertisement page. */
export type FieldBody =
  | { readonly kind: 'flags'; readonly value: string; readonly lines: readonly string[] }
  | {
      readonly kind: 'blueconnect';
      readonly company: Part;
      readonly status: Part & { readonly byte: number; readonly lines: readonly { label: string; value: string }[] };
      readonly version: Part;
      readonly tokens: readonly TokenPart[];
    }
  | { readonly kind: 'manufacturer'; readonly company: Part; readonly rest: string }
  | { readonly kind: 'uuids'; readonly uuids: readonly string[] }
  | { readonly kind: 'text'; readonly text: string; readonly mono: boolean };

/** One card: one AD structure, or one parsed field where the platform gives no bytes. */
export interface FieldCard {
  readonly key: string;
  readonly title: string;
  /** The AD type and the byte range of the structure; null where the platform gives no bytes. */
  readonly right: string | null;
  readonly body: FieldBody;
}

export interface FieldSection {
  readonly key: string;
  readonly title: string;
  readonly right: string | null;
  readonly cards: readonly FieldCard[];
}

const flagBits = [
  'LE Limited Discoverable',
  'LE General Discoverable',
  'BR/EDR not supported',
  'LE and BR/EDR controller',
  'LE and BR/EDR host',
];

const manufacturerDataLength = 2 + 2 + 2 * BlueConnectConstants.identityTokenLength;

function companyText(companyId: number): string {
  return `0x${companyId.toString(16).padStart(4, '0').toUpperCase()}`;
}

/**
 * The body of a manufacturer data field. `data` starts with the company id,
 * and `base` is the offset of its first byte in the section, or null where the
 * platform gives no offsets.
 */
export function manufacturerBody(data: Uint8Array, base: number | null, advertisement: Advertisement): FieldBody {
  const range = (first: number, last: number) => (base === null ? null : byteRange(base + first, base + last));
  const manufacturer = parseManufacturerData(data);
  if (manufacturer === null) return { kind: 'text', text: hexBytes(data), mono: true };
  const company = { value: companyText(manufacturer.companyId), range: range(0, 1) };
  const state = parseAdvertisedState(manufacturer.payload);
  if (
    manufacturer.companyId !== BlueConnectConstants.manufacturerCompanyId ||
    data.length !== manufacturerDataLength ||
    state === null
  ) {
    return { kind: 'manufacturer', company, rest: hexBytes(manufacturer.payload) };
  }
  const kit = modelName(state.model);
  const model = kit === null ? `Model ${state.model}` : `Model ${state.model}, ${kit}`;
  const lines = [
    { label: 'Bits 7–5', value: model },
    { label: 'Bits 4–2', value: `Reserved, ${state.reserved}` },
    { label: 'Bit 1', value: state.highPinned ? 'High pinned' : 'High empty' },
    { label: 'Bit 0', value: state.lowPinned ? 'Low pinned' : 'Low empty' },
  ];
  const length = BlueConnectConstants.identityTokenLength;
  const nonceLength = BlueConnectConstants.identityTokenNonceLength;
  const tokens = (['low', 'high'] as const).map((slot, index): TokenPart => {
    const start = 4 + index * length;
    const token = data.subarray(start, start + length);
    const matched = slot === 'low' ? advertisement.lowTokenMatches : advertisement.highTokenMatches;
    return {
      title: slot === 'low' ? 'Low-slot token' : 'High-slot token',
      range: range(start, start + length - 1),
      nonce: hexBytes(token.subarray(0, nonceLength)),
      tag: hexBytes(token.subarray(nonceLength)),
      matched,
      verdict: matched ? 'Match' : 'No match',
    };
  });
  return {
    kind: 'blueconnect',
    company,
    status: { value: hexByte(state.status), range: range(2, 2), byte: state.status, lines },
    version: { value: String(state.formatVersion), range: range(3, 3) },
    tokens,
  };
}

function structureCard(structure: AdStructure, advertisement: Advertisement): FieldCard {
  const end = adStructureEnd(structure) - 1;
  const right = `type ${hexByte(structure.type)}, ${byteRange(structure.offset, end)}`;
  const key = `${structure.offset}`;
  const data = structure.data;
  switch (structure.type) {
    case 0x01: {
      const value = data.length > 0 ? data[0] : 0;
      const lines = flagBits.flatMap((name, bit) => ((value >> bit) & 1 ? [`Bit ${bit}: ${name}`] : []));
      return { key, title: 'Flags', right, body: { kind: 'flags', value: hexByte(value), lines } };
    }
    case 0xff:
      return { key, title: 'Manufacturer data', right, body: manufacturerBody(data, structure.offset + 2, advertisement) };
    case 0x06:
    case 0x07: {
      const title = structure.type === 0x07 ? '128-bit service UUIDs' : '128-bit service UUIDs, incomplete list';
      if (data.length === 0 || data.length % 16 !== 0) return { key, title, right, body: { kind: 'text', text: hexBytes(data), mono: true } };
      const uuids = Array.from({ length: data.length / 16 }, (_, i) => formatUuid128(data.subarray(16 * i, 16 * i + 16)));
      return { key, title, right, body: { kind: 'uuids', uuids } };
    }
    case 0x08:
    case 0x09:
      return {
        key,
        title: structure.type === 0x09 ? 'Complete local name' : 'Shortened local name',
        right,
        body: { kind: 'text', text: utf8Decode(data), mono: false },
      };
    case 0x0a:
      if (data.length === 1) return { key, title: 'TX power level', right, body: { kind: 'text', text: `${(data[0] << 24) >> 24} dBm`, mono: false } };
      return { key, title: 'TX power level', right, body: { kind: 'text', text: hexBytes(data), mono: true } };
    default:
      return { key, title: `Type ${hexByte(structure.type)}`, right, body: { kind: 'text', text: hexBytes(data), mono: true } };
  }
}

function byteSection(key: string, title: string, bytes: Uint8Array, limit: number | null, advertisement: Advertisement): FieldSection {
  const right = limit === null ? `${bytes.length} bytes` : `${bytes.length} of ${limit} bytes`;
  const cards = parseAdStructures(bytes).structures.map((s) => structureCard(s, advertisement));
  return { key, title, right, cards };
}

/**
 * The byte sections of the Advertisement page: the advertising data and the
 * scan response, or the one joined record, or on iOS the parsed fields.
 */
export function fieldSections(advertisement: Advertisement, apple: boolean): FieldSection[] {
  const { advertisingData, scanResponse, joinedRecord } = advertisement.details;
  if (advertisingData !== undefined) {
    const sections = [byteSection('ad', 'Advertising data', advertisingData, legacyDataLimit, advertisement)];
    if (scanResponse !== undefined) sections.push(byteSection('sr', 'Scan response', scanResponse, legacyDataLimit, advertisement));
    return sections;
  }
  if (joinedRecord !== undefined) {
    return [byteSection('joined', 'Advertising data and scan response', joinedRecord, null, advertisement)];
  }
  if (!apple) return [];
  const details = advertisement.details;
  const cards: FieldCard[] = [];
  if (details.manufacturerData !== undefined) {
    cards.push({ key: 'manufacturer', title: 'Manufacturer data', right: null, body: manufacturerBody(details.manufacturerData, null, advertisement) });
  }
  if (details.serviceUuids !== undefined && details.serviceUuids.length > 0) {
    cards.push({
      key: 'uuids',
      title: 'Service UUIDs',
      right: null,
      body: { kind: 'uuids', uuids: details.serviceUuids },
    });
  }
  const serial = advertisedSerial(advertisement.localName);
  if (serial !== null) {
    cards.push({ key: 'name', title: 'Local name', right: null, body: { kind: 'text', text: serial, mono: false } });
  }
  if (details.advertisedTxPower !== undefined) {
    cards.push({ key: 'tx', title: 'TX power level', right: null, body: { kind: 'text', text: `${details.advertisedTxPower} dBm`, mono: false } });
  }
  return [{ key: 'fields', title: 'Advertised fields', right: null, cards }];
}
