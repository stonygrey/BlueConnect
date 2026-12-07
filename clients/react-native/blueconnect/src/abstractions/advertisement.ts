// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BlueConnectConstants } from './blueConnectOptions';

/** The current RSSI sample and the extremes seen so far, in dBm. */
export interface Rssi {
  readonly valueDbm: number;
  readonly minDbm: number;
  readonly maxDbm: number;
}

export function singleRssi(dbm: number): Rssi {
  return { valueDbm: dbm, minDbm: dbm, maxDbm: dbm };
}

/**
 * The manufacturer data of one advertisement, after the company id: a status
 * byte, a format version, and the identity tokens.
 */
export interface AdvertisedState {
  /** The status byte as received. */
  readonly status: number;
  /** The byte after the status byte; null when the manufacturer data ends at the status byte. */
  readonly formatVersion: number | null;
  /** Bit 0 or 1 of the status byte: at least one tier is pinned. */
  readonly isSecured: boolean;
  /** Bits 7 to 5 of the status byte: the model code, 0 to 7. 0 means that the device states no model. */
  readonly model: number;
  /** Bits 4 to 2 of the status byte, 0 to 7. The firmware sends 0. */
  readonly reserved: number;
  /** Bit 0 of the status byte: a client key is pinned in the low slot. */
  readonly lowPinned: boolean;
  /** Bit 1 of the status byte: a client key is pinned in the high slot. */
  readonly highPinned: boolean;
  /**
   * The two identity tokens, low slot then high. Empty unless the format
   * version is `BlueConnectConstants.advertisementFormatVersion`.
   */
  readonly identityTokens: Uint8Array;
}

/** Parses the bytes that follow the company id. Returns null when there is no status byte. */
export function parseAdvertisedState(payload: Uint8Array): AdvertisedState | null {
  if (payload.length < 1) return null;
  const status = payload[0];
  const tokensLength = 2 * BlueConnectConstants.identityTokenLength;
  const hasTokens = payload.length >= 2 + tokensLength && payload[1] === BlueConnectConstants.advertisementFormatVersion;
  return {
    status,
    formatVersion: payload.length >= 2 ? payload[1] : null,
    isSecured: (status & BlueConnectConstants.securedStatusMask) !== 0,
    model: status >> BlueConnectConstants.modelStatusShift,
    reserved: (status >> 2) & 0x07,
    lowPinned: (status & BlueConnectConstants.lowPrivilegeRegisteredFlag) !== 0,
    highPinned: (status & BlueConnectConstants.highPrivilegeRegisteredFlag) !== 0,
    identityTokens: hasTokens ? payload.slice(2, 2 + tokensLength) : new Uint8Array(0),
  };
}

/** The address type of an advertiser, where the platform reports it. */
export type AddressType = 'public' | 'random';

/**
 * What a backend reports about one packet beyond the fields every backend
 * fills. Each field is present only where the platform reports it, and the
 * registry keeps each from the last packet that supplied it.
 *
 * `advertisingData`, `scanResponse`, and `joinedRecord` are one group: a
 * packet that supplies any of them replaces all three, so an entry never
 * holds bytes from two different packets.
 */
export interface PacketDetails {
  /** The advertising data as received, without padding. */
  readonly advertisingData?: Uint8Array;
  /** The scan response as received, without padding. */
  readonly scanResponse?: Uint8Array;
  /**
   * The advertising data followed by the scan response, for a platform that
   * reports the two as one record and a record whose boundary
   * `splitJoinedRecord` cannot place.
   */
  readonly joinedRecord?: Uint8Array;
  /** True for a legacy advertising PDU, false for extended advertising. */
  readonly isLegacy?: boolean;
  /** 1 for LE 1M, 2 for LE 2M, 3 for LE Coded. */
  readonly primaryPhy?: number;
  /** The PHY of the auxiliary packets of an extended advertisement, coded as `primaryPhy`. */
  readonly secondaryPhy?: number;
  /** The transmit power in dBm that the controller reported for the packet. */
  readonly txPower?: number;
  readonly addressType?: AddressType;
  /** The PDU type, such as `ADV_IND`, where the platform reports it. */
  readonly pduType?: string;
  /**
   * The manufacturer data, company id first, for a platform that reports
   * parsed fields and no bytes.
   */
  readonly manufacturerData?: Uint8Array;
  /** The advertised service UUIDs, for a platform that reports parsed fields and no bytes. */
  readonly serviceUuids?: readonly string[];
  /** The TX Power Level field (AD type 0x0A) in dBm, for a platform that reports parsed fields and no bytes. */
  readonly advertisedTxPower?: number;
}

/**
 * One scanned device as last seen. A value snapshot: the scanner publishes a
 * new one on every packet. `timestamp` is milliseconds since the epoch.
 */
export interface Advertisement {
  /**
   * Identifies the device. For a device that the scanner recognizes by one
   * of its `BleScanner.identityKeys`, the id stays the same when the device
   * changes address. For any other device it is `platformId`, which changes
   * with the address.
   */
  readonly id: string;
  /**
   * The id the platform reported for the last advertisement: a UUID on Apple
   * and the MAC address on Android. The firmware advertises from a private
   * address that changes, and this id changes with it.
   */
  readonly platformId: string;
  readonly localName: string;
  readonly isConnectable: boolean;
  /** Bit 0 or 1 of the status byte: at least one tier is pinned. */
  readonly isSecured: boolean;
  /**
   * The model code the device advertises, 0 to 7. 0 means that the device
   * states no model. The firmware build sets the code, and the application
   * gives each code its meaning. Every unit of a model sends the same code.
   */
  readonly model: number;
  /** The advertised identity tokens, low slot then high; empty when the advertisement carries none. */
  readonly identityTokens: Uint8Array;
  readonly rssi: Rssi;
  /** When the last packet was received, in milliseconds since the epoch. */
  readonly timestamp: number;
  /** The status byte of the last packet that carried the manufacturer data; null before one has. */
  readonly status: number | null;
  /** The format version of the last packet that carried the manufacturer data; null when none has carried one. */
  readonly formatVersion: number | null;
  /** The packets merged into this entry since it was created. */
  readonly packetCount: number;
  /** When the entry's first packet was received. */
  readonly firstSeen: number;
  /** When the first packet at the current `platformId` was received. */
  readonly addressSince: number;
  /** The distinct platform ids seen under this entry since it was created. */
  readonly addressesSeen: number;
  /**
   * The advertising interval in milliseconds: the median of the last 32 gaps,
   * or fewer, between advertising events that are shorter than 1.5 times the
   * gap one eighth of the way up the sorted gaps; null until a second
   * advertising event.
   */
  readonly interval: number | null;
  /** True when an identity key the scanner holds for this entry's id verifies the low-slot token. */
  readonly lowTokenMatches: boolean;
  /** True when an identity key the scanner holds for this entry's id verifies the high-slot token. */
  readonly highTokenMatches: boolean;
  readonly details: PacketDetails;
}
