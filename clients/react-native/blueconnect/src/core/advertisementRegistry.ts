// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { AdvertisedState, Advertisement, Rssi } from '../abstractions/advertisement';
import { singleRssi } from '../abstractions/advertisement';
import type { ScanEvent } from '../abstractions/bleScanner';
import { BlueConnectConstants } from '../abstractions/blueConnectOptions';
import { AdvertisingIdentity, type IdentityKey } from '../secure/advertisingIdentity';

export interface Observation {
  /** The id that `identify` returned for the packet. */
  readonly id: string;
  readonly platformId: string;
  readonly localName: string;
  readonly isConnectable: boolean;
  /** Null for a packet without the Stony Grey manufacturer data. The entry then keeps its status and tokens. */
  readonly state: AdvertisedState | null;
  readonly dbm: number;
}

/**
 * The scan cache every backend shares: the last advertisement per device, the
 * identity keys, the event listeners, the devices with a connect in progress
 * (which do not expire), and the 5 s expiry sweep.
 */
export class AdvertisementRegistry {
  private readonly cache = new Map<string, Advertisement>();
  private readonly connections = new Set<string>();
  /** The device id last recognized at each platform id. */
  private readonly resolved = new Map<string, string>();
  /** The token keys of the application's pairings. */
  identityKeys: IdentityKey[] = [];
  private readonly listeners = new Set<(event: ScanEvent) => void>();
  private readonly expiry: ReturnType<typeof setInterval>;

  /** `minDbm` and `maxDbm` are exclusive bounds; samples outside them are ignored. */
  constructor(
    private readonly minDbm: number,
    private readonly maxDbm: number
  ) {
    this.expiry = setInterval(() => this.expireStaleEntries(), 5_000);
  }

  get peripherals(): Advertisement[] {
    return Array.from(this.cache.values());
  }

  /** The device's latest advertisement, or null when it is not in the cache. */
  current(id: string): Advertisement | null {
    return this.cache.get(id) ?? null;
  }

  lastSeen(id: string): number | null {
    return this.cache.get(id)?.timestamp ?? null;
  }

  /**
   * Waits until the device has advertised at or after `sinceMs`. Resolves to
   * false when it has not done so within `timeoutMs`.
   */
  seenSince(id: string, sinceMs: number, timeoutMs: number): Promise<boolean> {
    const seen = this.lastSeen(id);
    if (seen !== null && seen >= sinceMs) return Promise.resolve(true);
    return new Promise<boolean>((resolve) => {
      const finish = (heard: boolean) => {
        clearTimeout(timer);
        unsubscribe();
        resolve(heard);
      };
      const timer = setTimeout(() => finish(false), timeoutMs);
      const unsubscribe = this.onEvent((event) => {
        if (event.type !== 'expired' && event.advertisement.id === id) finish(true);
      });
    });
  }

  /**
   * Works out the `Advertisement.id` for a packet the platform reported under
   * `platformId`. A backend calls this first and keys everything else by the
   * result.
   *
   * A packet whose tokens match one of `identityKeys` gets that key's device
   * id, which is remembered for the platform id. A packet without tokens gets
   * the id remembered for its platform id.
   *
   * Pairing and unpairing change the keys, so the answer can change. The entry
   * under the old answer is then removed, so the device is not listed twice.
   */
  identify(platformId: string, state: AdvertisedState | null): string {
    const known = this.resolved.get(platformId);
    if (state === null) return known ?? platformId;
    const id = this.identityKeys.find((key) => AdvertisingIdentity.matches(key, state.identityTokens))?.deviceId;
    if (id === known) return id ?? platformId;
    if (id === undefined) {
      this.resolved.delete(platformId);
    } else {
      this.resolved.set(platformId, id);
    }
    // The entry under the old answer belongs to this platform id only if the
    // device was last seen there. A recognized device that has since been
    // seen at another address keeps its entry.
    const stale = known ?? platformId;
    const entry = this.cache.get(stale);
    if (entry && entry.platformId === platformId) {
      this.cache.delete(stale);
      this.emit({ type: 'expired', advertisement: entry });
    }
    return id ?? platformId;
  }

  onEvent(listener: (event: ScanEvent) => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  /** Merges one packet into the entry for `observation.id`. */
  observe(observation: Observation): void {
    const previous = this.cache.get(observation.id);
    const advertisement: Advertisement = {
      id: observation.id,
      platformId: observation.platformId,
      localName: observation.localName,
      isConnectable: observation.isConnectable,
      isSecured: observation.state?.isSecured ?? previous?.isSecured ?? false,
      identityTokens: observation.state?.identityTokens ?? previous?.identityTokens ?? new Uint8Array(0),
      rssi: previous ? this.mergeRssi(previous.rssi, observation.dbm) : singleRssi(observation.dbm),
      timestamp: Date.now(),
    };
    this.cache.set(observation.id, advertisement);
    this.emit({ type: previous ? 'updated' : 'added', advertisement });
  }

  /** Marks a device as connecting or connected so that it is not expired while it has stopped advertising. */
  register(id: string): void {
    this.connections.add(id);
  }

  unregister(id: string): void {
    this.connections.delete(id);
  }

  close(): void {
    clearInterval(this.expiry);
    this.listeners.clear();
  }

  private mergeRssi(previous: Rssi, dbm: number): Rssi {
    if (dbm > this.minDbm && dbm < this.maxDbm) {
      return { valueDbm: dbm, minDbm: Math.min(previous.minDbm, dbm), maxDbm: Math.max(previous.maxDbm, dbm) };
    }
    return previous;
  }

  private expireStaleEntries(): void {
    const cutoff = Date.now() - BlueConnectConstants.scannerExpirationMs;
    for (const advertisement of Array.from(this.cache.values())) {
      if (advertisement.timestamp < cutoff && !this.connections.has(advertisement.id)) {
        this.cache.delete(advertisement.id);
        this.emit({ type: 'expired', advertisement });
      }
    }
    // A platform id is remembered only while its device was last seen there.
    // A recognized device leaves one behind at every address change.
    for (const [platformId, id] of Array.from(this.resolved)) {
      if (this.cache.get(id)?.platformId !== platformId) this.resolved.delete(platformId);
    }
  }

  private emit(event: ScanEvent): void {
    for (const listener of Array.from(this.listeners)) {
      listener(event);
    }
  }
}
