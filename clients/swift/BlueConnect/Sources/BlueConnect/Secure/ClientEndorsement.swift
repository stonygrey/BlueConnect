// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// A client endorsement: a CA's Ed25519 signature over an app identity's public
/// key. The app sends it as the payload of Noise XX message 3, and the device
/// checks it against its CA root. It grants no privilege.
///
/// The blob is 97 bytes: a version byte (`0x01`), the 32-byte subject, and the
/// 64-byte signature. This library checks the layout and the subject only.
public enum ClientEndorsement {
    public static let version: UInt8 = 1
    public static let subjectLength = 32
    public static let signatureLength = 64
    public static let blobLength = 1 + subjectLength + signatureLength

    /// True when `blob` has the length and the version byte of an endorsement.
    public static func isBlob(_ blob: Data) -> Bool {
        blob.count == blobLength && blob.first == version
    }

    /// True when `blob` is an endorsement whose subject is `publicKey`. The
    /// device aborts the handshake when the subject is not the key the
    /// handshake proved, so an app stores an endorsement only for its own key.
    public static func isBlob(_ blob: Data, for publicKey: Data) -> Bool {
        isBlob(blob) && blob.dropFirst().prefix(subjectLength).elementsEqual(publicKey)
    }
}
