// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { ProductConstants } from '../abstractions/productConstants';
import { parseAdvertisedState } from '../abstractions/advertisement';
import { BlueConnectConstants } from '../abstractions/blueConnectOptions';
import { AdvertisementRegistry } from '../core/advertisementRegistry';
import { concatBytes } from '../core/bytes';
import { AdvertisingIdentity } from '../secure/advertisingIdentity';

/** The per-entry counts of `AdvertisementRegistry`, with a clock the test sets. */
describe('AdvertisementRegistry tracking', () => {
  let time = 1_000_000;
  let registry: AdvertisementRegistry;

  beforeEach(() => {
    jest.useFakeTimers();
    time = 1_000_000;
    registry = new AdvertisementRegistry(-127, 20, () => time);
  });
  afterEach(() => {
    registry.close();
    jest.useRealTimers();
  });

  const receive = (platformId: string, id = 'a', details?: Parameters<AdvertisementRegistry['observe']>[1]) =>
    registry.observe({ id, platformId, localName: `${ProductConstants.deviceName}`, isConnectable: true, state: null, dbm: -60 }, details);

  test('counts packets and keeps the first time', () => {
    receive('p1');
    time += 100;
    receive('p1');
    time += 100;
    receive('p1');
    const entry = registry.current('a')!;
    expect(entry.packetCount).toBe(3);
    expect(entry.firstSeen).toBe(1_000_000);
    expect(entry.timestamp).toBe(1_000_200);
  });

  test('the interval is absent until a gap, then the median of the last 32 gaps that are shorter than 1.5 times the shortest', () => {
    receive('p1');
    expect(registry.current('a')!.interval).toBeNull();
    for (const gap of [100, 300, 110]) {
      time += gap;
      receive('p1');
    }
    expect(registry.current('a')!.interval).toBe(105);
    time += 120;
    receive('p1');
    expect(registry.current('a')!.interval).toBe(110);
    // 32 gaps of 50 ms push the earlier gaps out.
    for (let i = 0; i < 32; i++) {
      time += 50;
      receive('p1');
    }
    expect(registry.current('a')!.interval).toBe(50);
  });

  test('the interval leaves out the gaps of missed advertising events', () => {
    // A device that advertises every 105 ms, received at 1, 2, 2, 3, 1, and 2
    // intervals apart. The median of all six gaps would be 210 ms.
    receive('p1');
    for (const gap of [105, 210, 210, 315, 105, 210]) {
      time += gap;
      receive('p1');
    }
    expect(registry.current('a')!.interval).toBe(105);
  });

  test('one short gap does not set the interval', () => {
    // The base gap is the second of the nine sorted gaps, 105 ms, so the 40 ms
    // gap is not the base and the interval stays at 105 ms.
    receive('p1');
    for (const gap of [40, 105, 210, 105, 105, 210, 105, 105, 105]) {
      time += gap;
      receive('p1');
    }
    expect(registry.current('a')!.interval).toBe(105);
  });

  test('a packet less than 20 ms after the start of an advertising event is part of that event', () => {
    // Each event is reported twice, as an advertisement and then a scan
    // response 2 ms later.
    receive('p1');
    for (const gap of [2, 98, 2, 104, 2]) {
      time += gap;
      receive('p1');
    }
    const entry = registry.current('a')!;
    expect(entry.packetCount).toBe(6);
    expect(entry.interval).toBe(103);
  });

  test('an address change resets the address age and counts the address', () => {
    receive('p1');
    time += 1_000;
    receive('p1');
    expect(registry.current('a')!.addressSince).toBe(1_000_000);
    time += 1_000;
    receive('p2');
    expect(registry.current('a')!).toMatchObject({ addressSince: 1_002_000, addressesSeen: 2, firstSeen: 1_000_000 });
    time += 1_000;
    receive('p1');
    expect(registry.current('a')!).toMatchObject({ addressSince: 1_003_000, addressesSeen: 2 });
  });

  test('an expired entry starts again from zero', () => {
    receive('p1');
    receive('p2');
    time += BlueConnectConstants.scannerExpirationMs + 10_000;
    jest.advanceTimersByTime(5_000);
    expect(registry.current('a')).toBeNull();
    receive('p3');
    expect(registry.current('a')!).toMatchObject({ packetCount: 1, addressesSeen: 1, interval: null, firstSeen: time });
  });

  test('the token-match flags are per slot and only for keys of the entry id', () => {
    const lowKey = Uint8Array.from({ length: 32 }, (_, i) => i + 1);
    const highKey = Uint8Array.from({ length: 32 }, (_, i) => i + 101);
    const nonce = Uint8Array.of(7, 0, 0, 0);
    const empty = new Uint8Array(BlueConnectConstants.identityTokenLength);
    const observe = (identityTokens: Uint8Array) => {
      const state = { ...parseAdvertisedState(Uint8Array.of(0x22, 1))!, identityTokens };
      const id = registry.identify('p1', state);
      registry.observe({ id, platformId: 'p1', localName: `${ProductConstants.deviceName}`, isConnectable: true, state, dbm: -60 });
      return registry.current(id)!;
    };

    registry.identityKeys = [{ deviceId: 'DEV', slot: 1, key: highKey }];
    expect(observe(concatBytes(empty, AdvertisingIdentity.createToken(highKey, nonce)))).toMatchObject({
      id: 'DEV',
      lowTokenMatches: false,
      highTokenMatches: true,
      status: 0x22,
      formatVersion: 1,
    });

    registry.identityKeys = [
      { deviceId: 'DEV', slot: 0, key: lowKey },
      { deviceId: 'DEV', slot: 1, key: highKey },
    ];
    expect(
      observe(concatBytes(AdvertisingIdentity.createToken(lowKey, nonce), AdvertisingIdentity.createToken(highKey, nonce)))
    ).toMatchObject({ lowTokenMatches: true, highTokenMatches: true });

    // A key filed under another device id does not mark this entry.
    registry.identityKeys = [{ deviceId: 'OTHER', slot: 0, key: lowKey }];
    const other = observe(concatBytes(AdvertisingIdentity.createToken(lowKey, nonce), empty));
    expect(other.id).toBe('OTHER');
    registry.identityKeys = [{ deviceId: 'DEV', slot: 1, key: highKey }];
    const unmatched = observe(concatBytes(empty, AdvertisingIdentity.createToken(lowKey, nonce)));
    expect(unmatched).toMatchObject({ id: 'p1', lowTokenMatches: false, highTokenMatches: false });
  });

  test('details are kept from the last packet that supplied them, and the bytes are replaced together', () => {
    const ad = Uint8Array.of(2, 1, 6);
    const sr = Uint8Array.of(1, 0xaa);
    receive('p1', 'a', { isLegacy: true, advertisingData: ad, scanResponse: sr });
    receive('p1');
    expect(registry.current('a')!.details).toEqual({ isLegacy: true, advertisingData: ad, scanResponse: sr });
    receive('p1', 'a', { joinedRecord: ad });
    expect(registry.current('a')!.details).toEqual({ isLegacy: true, joinedRecord: ad });
  });
});
