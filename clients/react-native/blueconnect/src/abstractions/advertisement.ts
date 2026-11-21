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
  /** Bit 0 or 1 of the status byte: at least one tier is pinned. */
  readonly isSecured: boolean;
  /**
   * The two identity tokens, low slot then high. Empty unless the format
   * version is `BlueConnectConstants.advertisementFormatVersion`.
   */
  readonly identityTokens: Uint8Array;
}

/** Parses the bytes that follow the company id. Returns null when there is no status byte. */
export function parseAdvertisedState(payload: Uint8Array): AdvertisedState | null {
  if (payload.length < 1) return null;
  const tokensLength = 2 * BlueConnectConstants.identityTokenLength;
  const hasTokens = payload.length >= 2 + tokensLength && payload[1] === BlueConnectConstants.advertisementFormatVersion;
  return {
    isSecured: (payload[0] & BlueConnectConstants.securedStatusMask) !== 0,
    identityTokens: hasTokens ? payload.slice(2, 2 + tokensLength) : new Uint8Array(0),
  };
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
  /** The advertised identity tokens, low slot then high; empty when the advertisement carries none. */
  readonly identityTokens: Uint8Array;
  readonly rssi: Rssi;
  readonly timestamp: number;
}
