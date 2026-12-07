// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { ProductConstants } from './productConstants';

/** Values shared with the firmware. */
export const BlueConnectConstants = {
  scannerExpirationMs: 60_000,
  linkServiceUuid: ProductConstants.serviceUuid,
  linkRxCharacteristicUuid: ProductConstants.rxCharacteristicUuid,
  linkTxCharacteristicUuid: ProductConstants.txCharacteristicUuid,
  manufacturerCompanyId: ProductConstants.manufacturerCompanyId,
  lowPrivilegeRegisteredFlag: 0x01,
  highPrivilegeRegisteredFlag: 0x02,
  securedStatusMask: 0x03,
  /**
   * The model code is bits 7 to 5 of the status byte: the byte shifted right
   * by this count. Bits 4 to 2 are reserved.
   */
  modelStatusShift: 5,
  /**
   * The format version of the manufacturer data, the byte after the status
   * byte. Version 1 is followed by two identity tokens, low slot then high.
   */
  advertisementFormatVersion: 0x01,
  identityTokenNonceLength: 4,
  identityTokenTagLength: 4,
  /** One identity token: a nonce followed by a truncated MAC. */
  identityTokenLength: 8,
  /**
   * Shown for a device that advertises no name. The firmware advertises its
   * serial number only while it is in registration mode.
   */
  anonymousDeviceName: ProductConstants.deviceName,
} as const;

/**
 * The name shown for a device: "<name> NNNN" when it advertises its serial
 * number NNNN as its local name, and "<name>" when it advertises none. The
 * firmware sends only the digits, to save advertising bytes.
 */
export function displayName(advertisedName: string | null | undefined): string {
  const anonymous = BlueConnectConstants.anonymousDeviceName;
  if (!advertisedName) return anonymous;
  return advertisedName.startsWith(anonymous) ? advertisedName : `${anonymous} ${advertisedName}`;
}

/**
 * Connection and command policy. The app uses the defaults as they stand;
 * there is no configuration file. Durations are milliseconds.
 */
export interface BlueConnectOptions {
  readonly connectTimeoutMs: number;
  readonly commandTimeoutMs: number;
  /** The whole retry window. Zero retries until the caller stops. */
  readonly connectRetryTimeoutMs: number;
  readonly retryOnlyWhileAdvertising: boolean;
  readonly minCycleDelayMs: number;
  readonly maxCycleDelayMs: number;
  readonly serviceUuid: string;
  readonly rxCharacteristicUuid: string;
  readonly txCharacteristicUuid: string;
  readonly manufacturerCompanyId: number;
  /**
   * When true, a link logs each request and response as plaintext, in a
   * `_BLE_IO plain` line beside the `message` line that holds the same bytes
   * encrypted. It is true in `defaultOptions` but may be disabled if necessary.
   * A log then holds everything the commands carried, so a product whose
   * commands carry secrets sets it to false. `SecurePeripheral` reads the value
   * when it is constructed, so a session keeps the setting it was created with.
   */
  readonly logPlaintext: boolean;
}

export const defaultOptions: BlueConnectOptions = {
  connectTimeoutMs: 15_000,
  commandTimeoutMs: 10_000,
  connectRetryTimeoutMs: 30_000,
  retryOnlyWhileAdvertising: true,
  minCycleDelayMs: 1_000,
  maxCycleDelayMs: 5_000,
  serviceUuid: BlueConnectConstants.linkServiceUuid,
  rxCharacteristicUuid: BlueConnectConstants.linkRxCharacteristicUuid,
  txCharacteristicUuid: BlueConnectConstants.linkTxCharacteristicUuid,
  manufacturerCompanyId: BlueConnectConstants.manufacturerCompanyId,
  logPlaintext: true,
};
