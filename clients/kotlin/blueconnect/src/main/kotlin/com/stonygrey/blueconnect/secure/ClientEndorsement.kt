// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.secure

/**
 * A client endorsement: a CA's Ed25519 signature over an app identity's public
 * key. The app sends it as the payload of Noise XX message 3, and the device
 * checks it against its CA root. It grants no privilege.
 *
 * The blob is 97 bytes: a version byte (`0x01`), the 32-byte subject, and the
 * 64-byte signature. This library checks the layout and the subject only.
 */
object ClientEndorsement {
    const val VERSION: Byte = 1
    const val SUBJECT_LENGTH = 32
    const val SIGNATURE_LENGTH = 64
    const val BLOB_LENGTH = 1 + SUBJECT_LENGTH + SIGNATURE_LENGTH

    /** True when [blob] has the length and the version byte of an endorsement. */
    fun isBlob(blob: ByteArray): Boolean = blob.size == BLOB_LENGTH && blob[0] == VERSION

    /**
     * True when [blob] is an endorsement whose subject is [publicKey]. The
     * device aborts the handshake when the subject is not the key the
     * handshake proved, so an app stores an endorsement only for its own key.
     */
    fun isBlob(blob: ByteArray, publicKey: ByteArray): Boolean =
        isBlob(blob) && blob.copyOfRange(1, 1 + SUBJECT_LENGTH).contentEquals(publicKey)
}
