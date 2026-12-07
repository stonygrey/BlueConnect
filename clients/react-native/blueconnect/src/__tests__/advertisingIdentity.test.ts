// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { parseAdvertisedState } from '../abstractions/advertisement';
import { BlueConnectConstants } from '../abstractions/blueConnectOptions';
import { concatBytes } from '../core/bytes';
import { AdvertisingIdentity } from '../secure/advertisingIdentity';

const bytes = (hex: string) => Uint8Array.from(hex.match(/../g)!, (b) => parseInt(b, 16));
const hex = (data: Uint8Array) => Array.from(data, (b) => b.toString(16).padStart(2, '0')).join('').toUpperCase();
const random = (length: number) => Uint8Array.from({ length }, () => Math.floor(Math.random() * 256));

describe('AdvertisingIdentity', () => {
  const nonce = Uint8Array.of(0x10, 0x20, 0x30, 0x40);
  const tokenLength = BlueConnectConstants.identityTokenLength;
  // The RFC 7748 section 6.1 key pairs.
  const alicePrivate = bytes('77076D0A7318A57D3C16C17251B26645DF4C2F87EBC0992AB177FBA51DB92C2A');
  const alicePublic = bytes('8520F0098930A754748B7DDCB43EF75A0DBF3A0D26381AF4EBA4A98EAA9B4E6A');
  const bobPrivate = bytes('5DAB087E624A8A4B79E17F8B83800EE66F3BB1292618B6FD1C2F8B27FF88E0EB');
  const bobPublic = bytes('DE9EDB7D7B7DC1B4D35B61C2ECE435373F8343C85B78674DADFC7E146F882B4F');

  test('the client and the device derive the same key from opposite halves of the registration', () => {
    const clientKey = AdvertisingIdentity.deriveKey(alicePrivate, bobPublic);
    expect(clientKey).not.toBeNull();
    expect(clientKey).toEqual(AdvertisingIdentity.deriveKey(bobPrivate, alicePublic));
  });

  // The firmware computes the same bytes in C. A change to the HKDF inputs
  // or to the token layout fails this test.
  test('the key and the token match the fixed vector', () => {
    const key = AdvertisingIdentity.deriveKey(alicePrivate, bobPublic)!;
    expect(hex(key)).toBe('3DE8821907D628A2449FF0D9A476D55F2C2D68EB92610E60A1260AB72953589C');
    expect(hex(AdvertisingIdentity.createToken(key, nonce))).toBe('1020304023EB49BE');
  });

  test('an all-zero peer key is refused', () => {
    expect(AdvertisingIdentity.deriveKey(alicePrivate, new Uint8Array(32))).toBeNull();
  });

  test('a token in the low slot matches low and not high', () => {
    const key = random(32);
    const tokens = concatBytes(AdvertisingIdentity.createToken(key, nonce), random(tokenLength));
    expect(AdvertisingIdentity.matches({ deviceId: '', slot: 0, key }, tokens)).toBe(true);
    expect(AdvertisingIdentity.matches({ deviceId: '', slot: 1, key }, tokens)).toBe(false);
  });

  test('a token from another registration does not match', () => {
    const tokens = concatBytes(new Uint8Array(tokenLength), AdvertisingIdentity.createToken(random(32), nonce));
    expect(AdvertisingIdentity.matches({ deviceId: '', slot: 1, key: random(32) }, tokens)).toBe(false);
  });

  test('an advertisement without tokens matches nothing', () => {
    expect(AdvertisingIdentity.matches({ deviceId: '', slot: 0, key: random(32) }, new Uint8Array(0))).toBe(false);
  });

  test('a version 1 payload parses into the status and both tokens', () => {
    const payload = Uint8Array.from({ length: 2 + 2 * tokenLength }, (_, i) => i);
    payload[0] = BlueConnectConstants.highPrivilegeRegisteredFlag;
    payload[1] = BlueConnectConstants.advertisementFormatVersion;
    const state = parseAdvertisedState(payload)!;
    expect(state.isSecured).toBe(true);
    expect(state.identityTokens).toEqual(payload.slice(2));
  });

  // The status byte of a firmware without tokens still parses.
  test('a status byte alone parses into the status and no tokens', () => {
    const state = parseAdvertisedState(Uint8Array.of(0))!;
    expect(state.isSecured).toBe(false);
    expect(state.identityTokens.length).toBe(0);
    expect(parseAdvertisedState(new Uint8Array(0))).toBeNull();
  });

  // The model code is bits 7 to 5 of the status byte, and the registration state is
  // bits 0 and 1. Each is read without regard to the other.
  test.each([
    [0x00, 0, false], [0x01, 0, true], [0x02, 0, true], [0x03, 0, true],
    [0x20, 1, false], [0x41, 2, true], [0x62, 3, true], [0xe3, 7, true],
  ])('status %i parses into model %i and secured %s', (status, model, secured) => {
    const state = parseAdvertisedState(Uint8Array.of(status, BlueConnectConstants.advertisementFormatVersion))!;
    expect(state.model).toBe(model);
    expect(state.isSecured).toBe(secured);
  });

  // Bits 4 to 2 of the status byte are reserved.
  test.each([
    [0x1c, 0, false], [0x5d, 2, true], [0x7c, 3, false],
  ])('the reserved bits of status %i change neither model %i nor secured %s', (status, model, secured) => {
    const state = parseAdvertisedState(Uint8Array.of(status, BlueConnectConstants.advertisementFormatVersion))!;
    expect(state.model).toBe(model);
    expect(state.isSecured).toBe(secured);
  });

  test('the device id comes from the device public key', () => {
    const id = AdvertisingIdentity.deviceId(bobPublic);
    expect(id.length).toBe(16);
    expect(id).toBe(AdvertisingIdentity.deviceId(bobPublic));
    expect(id).not.toBe(AdvertisingIdentity.deviceId(alicePublic));
  });
});
