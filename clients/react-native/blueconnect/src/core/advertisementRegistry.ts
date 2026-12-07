// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { AdvertisedState, Advertisement, PacketDetails, Rssi } from '../abstractions/advertisement';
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

/** The number of recent gaps between advertising events that `Advertisement.interval` is worked out from. */
const intervalGapCount = 32;

/**
 * The shortest advertising interval that Bluetooth LE allows, in
 * milliseconds. A packet received sooner than this after the start of an
 * advertising event is part of that event.
 */
const sameEventMs = 20;

/** What the registry records for an entry beyond its `Advertisement`. */
interface Track {
  /** The platform ids seen under the entry. */
  readonly platformIds: Set<string>;
  /** The last gaps between advertising events, oldest first, in milliseconds. */
  readonly gaps: number[];
  /** When the first packet of the entry's last advertising event was received. */
  eventStart: number | null;
}

/**
 * The scan cache every backend shares: the last advertisement per device, the
 * identity keys, the event listeners, the devices with a connect in progress
 * (which do not expire), and the 5 s expiry sweep.
 *
 * Each entry also counts its packets, the gaps between its advertising events,
 * and the platform ids it was seen at. An entry that expires or is removed starts from zero
 * when its device is seen again.
 */
export class AdvertisementRegistry {
  private readonly cache = new Map<string, Advertisement>();
  private readonly tracks = new Map<string, Track>();
  private readonly connections = new Set<string>();
  /** The device id last recognized at each platform id. */
  private readonly resolved = new Map<string, string>();
  /** The token keys of the application's registrations. */
  identityKeys: IdentityKey[] = [];
  private readonly listeners = new Set<(event: ScanEvent) => void>();
  private readonly expiry: ReturnType<typeof setInterval>;

  /**
   * `minDbm` and `maxDbm` are exclusive bounds; samples outside them are
   * ignored. `now` returns the time in milliseconds since the epoch; tests
   * pass a clock they control.
   */
  constructor(
    private readonly minDbm: number,
    private readonly maxDbm: number,
    private readonly now: () => number = () => Date.now()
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
   * Calls `listener` once, with the first advertisement of the device that
   * comes from a platform id other than `platformId`. A recognized device
   * keeps its id when it changes address, so a caller that is connecting to
   * `platformId` learns here that the device has left it. A device that
   * changed address before the call is reported from the cache, during the
   * call. Returns the function that withdraws the listener.
   */
  onHeardAtAnotherAddress(id: string, platformId: string, listener: (advertisement: Advertisement) => void): () => void {
    let waiting = true;
    const stop = (): void => {
      waiting = false;
      unsubscribe();
    };
    const report = (advertisement: Advertisement): void => {
      if (!waiting || advertisement.id !== id || advertisement.platformId === platformId) return;
      stop();
      listener(advertisement);
    };
    const unsubscribe = this.onEvent((event) => {
      if (event.type !== 'expired') report(event.advertisement);
    });
    const cached = this.cache.get(id);
    if (cached) report(cached);
    return stop;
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
   * A new or cleared registration changes the keys, so the answer can change. The entry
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
      this.tracks.delete(stale);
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

  /**
   * Merges one packet into the entry for `observation.id`. `details` is what
   * the backend reports about the packet beyond `observation`; the entry
   * keeps each detail from the last packet that supplied it.
   */
  observe(observation: Observation, details?: PacketDetails): void {
    const now = this.now();
    const previous = this.cache.get(observation.id);
    let track = this.tracks.get(observation.id);
    if (!previous || !track) {
      track = { platformIds: new Set(), gaps: [], eventStart: null };
      this.tracks.set(observation.id, track);
    }
    // iOS reports a scan response apart from its advertisement, a millisecond
    // or two later, and it is not a new advertising event.
    if (track.eventStart === null || now - track.eventStart >= sameEventMs) {
      if (track.eventStart !== null) {
        track.gaps.push(now - track.eventStart);
        if (track.gaps.length > intervalGapCount) track.gaps.shift();
      }
      track.eventStart = now;
    }
    track.platformIds.add(observation.platformId);
    const state = observation.state;
    const identityTokens = state?.identityTokens ?? previous?.identityTokens ?? new Uint8Array(0);
    const advertisement: Advertisement = {
      id: observation.id,
      platformId: observation.platformId,
      localName: observation.localName,
      isConnectable: observation.isConnectable,
      isSecured: state?.isSecured ?? previous?.isSecured ?? false,
      model: state?.model ?? previous?.model ?? 0,
      identityTokens,
      rssi: previous ? this.mergeRssi(previous.rssi, observation.dbm) : singleRssi(observation.dbm),
      timestamp: now,
      status: state?.status ?? previous?.status ?? null,
      formatVersion: state ? state.formatVersion : (previous?.formatVersion ?? null),
      packetCount: (previous?.packetCount ?? 0) + 1,
      firstSeen: previous?.firstSeen ?? now,
      addressSince: previous && previous.platformId === observation.platformId ? previous.addressSince : now,
      addressesSeen: track.platformIds.size,
      interval: interval(track.gaps),
      lowTokenMatches: this.tokenMatches(observation.id, 0, identityTokens),
      highTokenMatches: this.tokenMatches(observation.id, 1, identityTokens),
      details: mergeDetails(previous?.details ?? {}, details),
    };
    this.cache.set(observation.id, advertisement);
    this.emit({ type: previous ? 'updated' : 'added', advertisement });
  }

  /** True when an identity key for device `id` in `slot` (0 for low, 1 for high) verifies the advertised token in that slot. */
  private tokenMatches(id: string, slot: number, identityTokens: Uint8Array): boolean {
    return this.identityKeys.some(
      (key) => key.deviceId === id && key.slot === slot && AdvertisingIdentity.matches(key, identityTokens)
    );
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
    const cutoff = this.now() - BlueConnectConstants.scannerExpirationMs;
    for (const advertisement of Array.from(this.cache.values())) {
      if (advertisement.timestamp < cutoff && !this.connections.has(advertisement.id)) {
        this.cache.delete(advertisement.id);
        this.tracks.delete(advertisement.id);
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

/**
 * The median of the gaps shorter than 1.5 times a base gap, the mean of the
 * two middle gaps for an even count; null for none. A scanner does not
 * receive every advertising event, so some gaps span two or more intervals.
 * The base gap is the gap one eighth of the way up the sorted gaps, so that a
 * few gaps shorter than the interval do not set it.
 */
function interval(gaps: readonly number[]): number | null {
  if (gaps.length === 0) return null;
  const all = [...gaps].sort((a, b) => a - b);
  const base = all[Math.floor(all.length / 8)];
  const sorted = all.filter((gap) => gap < base * 1.5);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

/**
 * The details of an entry after a packet: each field the packet supplied
 * replaces the entry's. The three byte fields are replaced together.
 */
function mergeDetails(previous: PacketDetails, supplied: PacketDetails | undefined): PacketDetails {
  if (supplied === undefined) return previous;
  const suppliesBytes =
    supplied.advertisingData !== undefined || supplied.scanResponse !== undefined || supplied.joinedRecord !== undefined;
  const kept: PacketDetails = suppliesBytes
    ? { ...previous, advertisingData: undefined, scanResponse: undefined, joinedRecord: undefined }
    : previous;
  const merged: Record<string, unknown> = { ...kept };
  for (const [key, value] of Object.entries(supplied)) {
    if (value !== undefined) merged[key] = value;
  }
  for (const key of Object.keys(merged)) {
    if (merged[key] === undefined) delete merged[key];
  }
  return merged as PacketDetails;
}
