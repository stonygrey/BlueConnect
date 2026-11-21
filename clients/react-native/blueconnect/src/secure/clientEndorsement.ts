// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { bytesEqual } from '../core/bytes';

/**
 * A client endorsement: a CA's Ed25519 signature over an app identity's public
 * key. The app sends it as the payload of Noise XX message 3, and the device
 * checks it against its CA root. It grants no privilege.
 *
 * The blob is 97 bytes: a version byte (`0x01`), the 32-byte subject, and the
 * 64-byte signature. This library checks the layout and the subject only.
 */
export const ClientEndorsement = {
  version: 1,
  subjectLength: 32,
  signatureLength: 64,
  blobLength: 97,

  /** True when `blob` has the length and the version byte of an endorsement. */
  isBlob(blob: Uint8Array): boolean {
    return blob.length === ClientEndorsement.blobLength && blob[0] === ClientEndorsement.version;
  },

  /**
   * True when `blob` is an endorsement whose subject is `publicKey`. The
   * device aborts the handshake when the subject is not the key the
   * handshake proved, so an app stores an endorsement only for its own key.
   */
  isBlobFor(blob: Uint8Array, publicKey: Uint8Array): boolean {
    return ClientEndorsement.isBlob(blob) && bytesEqual(blob.subarray(1, 1 + ClientEndorsement.subjectLength), publicKey);
  },
} as const;
