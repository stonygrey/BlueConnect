// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { x25519 } from '@noble/curves/ed25519';
import { hkdf } from '@noble/hashes/hkdf';
import { hmac } from '@noble/hashes/hmac';
import { sha256 } from '@noble/hashes/sha2';

import { BlueConnectConstants } from '../abstractions/blueConnectOptions';
import { concatBytes, isZero, utf8Encode } from '../core/bytes';

const keyLength = 32;
const info = utf8Encode('BlueConnectAdv/1');

/**
 * What a scanner needs to recognize one registered device: the token key for one
 * privilege slot, and the id to list the device under. A client registered in both
 * slots gives the scanner two keys with the same id.
 */
export interface IdentityKey {
  /** The id the scanner gives the device at every address. */
  readonly deviceId: string;
  /** The slot of the advertised tokens the key belongs to: 0 for low, 1 for high. */
  readonly slot: number;
  /** The token key. It verifies tokens and cannot open a session. */
  readonly key: Uint8Array;
}

/**
 * Recognizes a registered device from its advertisement. The device's address
 * changes and no bond exists to resolve it. The manufacturer data carries one
 * token per privilege slot: a nonce and a truncated HMAC of it, redrawn with
 * every address.
 *
 * The HMAC key is HKDF-SHA256 (no salt, info `BlueConnectAdv/1`) of the X25519
 * shared secret between this client's static key and the device's. Both sides
 * can compute it once they have pinned each other.
 *
 * The firmware computes the same bytes in `link_adv_tokens`.
 */
export const AdvertisingIdentity = {
  /**
   * Derives the token key for one registration from this client's private key and
   * the device's public key. Returns null when the peer key is not a usable
   * X25519 public key, such as a low-order point.
   */
  deriveKey(privateKey: Uint8Array, peerPublicKey: Uint8Array): Uint8Array | null {
    if (privateKey.length !== keyLength || peerPublicKey.length !== keyLength) return null;
    let shared: Uint8Array;
    try {
      shared = x25519.getSharedSecret(privateKey, peerPublicKey);
    } catch {
      return null;
    }
    if (isZero(shared)) return null;
    return hkdf(sha256, shared, undefined, info, keyLength);
  },

  /**
   * The id a scanner gives a recognized device: the first eight bytes of the
   * SHA-256 of the device's public key, in upper-case hex. It is the same for
   * every client and both tiers.
   */
  deviceId(devicePublicKey: Uint8Array): string {
    return Array.from(sha256(devicePublicKey).subarray(0, 8), (b) => b.toString(16).padStart(2, '0'))
      .join('')
      .toUpperCase();
  },

  /**
   * The token a device holding `key` advertises for `nonce`: the nonce, then
   * the first four bytes of HMAC-SHA256 of the nonce.
   */
  createToken(key: Uint8Array, nonce: Uint8Array): Uint8Array {
    return concatBytes(nonce, hmac(sha256, key, nonce).subarray(0, BlueConnectConstants.identityTokenTagLength));
  },

  /**
   * True when the advertised tokens carry a valid token for the key in its
   * slot. A match is a hint, because a recorded advertisement can be
   * replayed. The link handshake authenticates the device.
   */
  matches(identityKey: IdentityKey, identityTokens: Uint8Array): boolean {
    const length = BlueConnectConstants.identityTokenLength;
    const offset = identityKey.slot * length;
    if (identityKey.slot < 0 || identityTokens.length < offset + length) return false;
    const token = identityTokens.subarray(offset, offset + length);
    const expected = AdvertisingIdentity.createToken(
      identityKey.key,
      token.subarray(0, BlueConnectConstants.identityTokenNonceLength)
    );
    // Every byte is compared, so the time taken does not depend on where
    // the first difference is.
    let difference = 0;
    for (let i = 0; i < length; i++) {
      difference |= expected[i] ^ token[i];
    }
    return difference === 0;
  },
} as const;
