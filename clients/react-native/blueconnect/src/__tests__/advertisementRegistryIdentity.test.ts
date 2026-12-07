// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { parseAdvertisedState } from '../abstractions/advertisement';
import type { ScanEventType } from '../abstractions/bleScanner';
import { BlueConnectConstants } from '../abstractions/blueConnectOptions';
import { AdvertisementRegistry } from '../core/advertisementRegistry';
import { concatBytes } from '../core/bytes';
import { AdvertisingIdentity } from '../secure/advertisingIdentity';

describe('AdvertisementRegistry identity', () => {
  const deviceId = 'DEVICE';
  const low = 0;
  const high = 1;
  const firstAddress = 'AA:AA:AA:AA:AA:01';
  const secondAddress = 'AA:AA:AA:AA:AA:02';
  const lowKey = Uint8Array.from({ length: 32 }, (_, i) => i + 1);
  const highKey = Uint8Array.from({ length: 32 }, (_, i) => i + 101);
  let registry: AdvertisementRegistry;

  beforeEach(() => {
    jest.useFakeTimers();
    registry = new AdvertisementRegistry(-127, 20);
  });
  afterEach(() => {
    registry.close();
    jest.useRealTimers();
  });

  // The identity tokens a device would advertise: a valid token in each slot
  // a key is given for, and zeros in the other.
  const tokens = (keys: { low?: Uint8Array; high?: Uint8Array }, nonce: number) => {
    const n = Uint8Array.of(nonce, 0, 0, 0);
    const empty = new Uint8Array(BlueConnectConstants.identityTokenLength);
    return concatBytes(
      keys.low ? AdvertisingIdentity.createToken(keys.low, n) : empty,
      keys.high ? AdvertisingIdentity.createToken(keys.high, n) : empty
    );
  };

  // Does what a backend does with one packet from an address, with
  // manufacturer data when tokens are given. Returns the id the packet was
  // filed under.
  const receive = (platformId: string, identityTokens: Uint8Array | null) => {
    const state = identityTokens
      ? { ...parseAdvertisedState(Uint8Array.of(0x03, BlueConnectConstants.advertisementFormatVersion))!, identityTokens }
      : null;
    const id = registry.identify(platformId, state);
    registry.observe({ id, platformId, localName: 'fake', isConnectable: true, state, dbm: -50 });
    return id;
  };

  test('a recognized device keeps its entry across an address change', () => {
    registry.identityKeys = [{ deviceId, slot: high, key: highKey }];
    const types: ScanEventType[] = [];
    registry.onEvent((e) => types.push(e.type));

    receive(firstAddress, tokens({ high: highKey }, 1));
    receive(secondAddress, tokens({ high: highKey }, 2));

    expect(registry.peripherals).toHaveLength(1);
    expect(registry.peripherals[0].id).toBe(deviceId);
    expect(registry.peripherals[0].platformId).toBe(secondAddress);
    expect(types).toEqual(['added', 'updated']);
  });

  test('an unrecognized device is keyed by its address', () => {
    registry.identityKeys = [{ deviceId, slot: high, key: highKey }];

    receive(firstAddress, tokens({ high: lowKey }, 1));
    receive(secondAddress, tokens({ high: lowKey }, 2));

    expect(registry.peripherals.map((a) => a.id).sort()).toEqual([firstAddress, secondAddress]);
  });

  test('a packet without tokens goes to the device recognized at its address', () => {
    registry.identityKeys = [{ deviceId, slot: low, key: lowKey }];
    receive(firstAddress, tokens({ low: lowKey }, 1));

    expect(receive(firstAddress, null)).toBe(deviceId);
    expect(registry.peripherals).toHaveLength(1);
    expect(registry.peripherals[0].identityTokens.length).toBeGreaterThan(0);
  });

  test('clearing the key returns the device to its address', () => {
    registry.identityKeys = [{ deviceId, slot: high, key: highKey }];
    receive(firstAddress, tokens({ high: highKey }, 1));

    registry.identityKeys = [];
    receive(firstAddress, tokens({ high: highKey }, 1));

    expect(registry.peripherals.map((a) => a.id)).toEqual([firstAddress]);
  });

  test('setting the key moves the device to its id', () => {
    receive(firstAddress, tokens({ high: highKey }, 1));

    registry.identityKeys = [{ deviceId, slot: high, key: highKey }];
    receive(firstAddress, tokens({ high: highKey }, 1));

    expect(registry.peripherals.map((a) => a.id)).toEqual([deviceId]);
  });

  test('without keys the id is the platform id', () => {
    expect(receive(firstAddress, tokens({ high: highKey }, 1))).toBe(firstAddress);
  });

  // This is what a connect attempt reads.
  test('current follows the device to the new address', () => {
    registry.identityKeys = [{ deviceId, slot: high, key: highKey }];
    const id = receive(firstAddress, tokens({ high: highKey }, 1));

    receive(secondAddress, tokens({ high: highKey }, 2));

    expect(registry.current(id)?.platformId).toBe(secondAddress);
  });

  // A listener that waits at the first address gets the advertisement from
  // the second address, and not one from the first address or from another
  // device.
  test('onHeardAtAnotherAddress reports the advertisement from the new address', () => {
    registry.identityKeys = [{ deviceId, slot: high, key: highKey }];
    receive(firstAddress, tokens({ high: highKey }, 1));
    const heard: string[] = [];
    registry.onHeardAtAnotherAddress(deviceId, firstAddress, (advertisement) => heard.push(advertisement.platformId));

    receive(firstAddress, tokens({ high: highKey }, 2));
    receive('AA:AA:AA:AA:AA:03', tokens({ high: lowKey }, 3));
    expect(heard).toEqual([]);
    receive(secondAddress, tokens({ high: highKey }, 4));
    receive(firstAddress, tokens({ high: highKey }, 5));

    expect(heard).toEqual([secondAddress]);
  });

  test('onHeardAtAnotherAddress reads the cache first', () => {
    registry.identityKeys = [{ deviceId, slot: high, key: highKey }];
    receive(firstAddress, tokens({ high: highKey }, 1));
    receive(secondAddress, tokens({ high: highKey }, 2));
    const heard: string[] = [];

    registry.onHeardAtAnotherAddress(deviceId, firstAddress, (advertisement) => heard.push(advertisement.platformId));

    expect(heard).toEqual([secondAddress]);
  });

  test('a withdrawn onHeardAtAnotherAddress listener is not called', () => {
    registry.identityKeys = [{ deviceId, slot: high, key: highKey }];
    receive(firstAddress, tokens({ high: highKey }, 1));
    const heard: string[] = [];
    const stop = registry.onHeardAtAnotherAddress(deviceId, firstAddress, (advertisement) => heard.push(advertisement.platformId));

    stop();
    receive(secondAddress, tokens({ high: highKey }, 2));

    expect(heard).toEqual([]);
  });

  test('a device is recognized by either slot, and only in the slot its key was given for', () => {
    registry.identityKeys = [
      { deviceId, slot: low, key: lowKey },
      { deviceId, slot: high, key: highKey },
    ];

    expect(receive('AA:AA:AA:AA:AA:01', tokens({ low: lowKey }, 1))).toBe(deviceId);
    expect(receive('AA:AA:AA:AA:AA:02', tokens({ high: highKey }, 1))).toBe(deviceId);
    expect(receive('AA:AA:AA:AA:AA:03', tokens({ low: highKey, high: lowKey }, 1))).toBe('AA:AA:AA:AA:AA:03');
  });

  test('two registered devices keep their own ids', () => {
    registry.identityKeys = [
      { deviceId: 'FIRST', slot: high, key: highKey },
      { deviceId: 'SECOND', slot: high, key: lowKey },
    ];

    expect(receive(firstAddress, tokens({ high: highKey }, 1))).toBe('FIRST');
    expect(receive(secondAddress, tokens({ high: lowKey }, 1))).toBe('SECOND');
    expect(registry.peripherals).toHaveLength(2);
  });

  test('seenSince resolves at once, on the next advertisement, or false after the timeout', async () => {
    receive(firstAddress, null);
    const now = Date.now();

    await expect(registry.seenSince(firstAddress, now - 1000, 50)).resolves.toBe(true);

    const silent = registry.seenSince(firstAddress, now + 1000, 50);
    jest.advanceTimersByTime(60);
    await expect(silent).resolves.toBe(false);

    const later = registry.seenSince(firstAddress, now + 1000, 5000);
    receive(firstAddress, null);
    await expect(later).resolves.toBe(true);
  });
});
