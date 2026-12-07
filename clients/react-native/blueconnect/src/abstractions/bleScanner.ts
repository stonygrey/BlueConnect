// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { IdentityKey } from '../secure/advertisingIdentity';
import type { Advertisement } from './advertisement';
import type { BlePeripheral } from './blePeripheral';

export type ScanEventType = 'added' | 'updated' | 'expired';

export interface ScanEvent {
  readonly type: ScanEventType;
  readonly advertisement: Advertisement;
}

/**
 * A BLE central that scans for BlueConnect devices and creates peripherals for
 * them. Backends implement it over the shared `AdvertisementRegistry`.
 */
export interface BleScanner {
  /** Every device seen within the last `BlueConnectConstants.scannerExpirationMs`. */
  readonly peripherals: Advertisement[];
  readonly isScanning: boolean;
  /**
   * The token keys of the app's registrations, one per device and tier. A device
   * whose tokens match one is listed under that key's device id at every
   * address. Set the list again whenever a registration changes.
   */
  identityKeys: IdentityKey[];
  /** Starts scanning. Resolves once the radio is on and the scan is running. */
  start(): Promise<void>;
  /** Scan events; a late listener sees only what happens after it subscribes. Returns the unsubscribe function. */
  onEvent(listener: (event: ScanEvent) => void): () => void;
  /** When `id` was last seen, in milliseconds since the epoch, or null once it has expired from the cache. */
  lastSeen(id: string): number | null;
  /** The device's latest advertisement, or null when it is not in the cache. */
  current(id: string): Advertisement | null;
  /**
   * Waits until the device has advertised at or after `sinceMs`. Resolves to
   * false when it has not done so within `timeoutMs`.
   */
  seenSince(id: string, sinceMs: number, timeoutMs: number): Promise<boolean>;
  /** A peripheral for a device still in the cache. Throws `InvalidStateError` once the entry has expired. */
  createPeripheral(advertisement: Advertisement): BlePeripheral;
}
