// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

/// A client endorsement: a CA's Ed25519 signature over an app identity's public
/// key. The app sends it as the payload of Noise XX message 3, and the device
/// checks it against its CA root. It grants no privilege.
///
/// The blob is 97 bytes: a version byte (`0x01`), the 32-byte subject, and the
/// 64-byte signature. This library checks the layout and the subject only.
abstract final class ClientEndorsement {
  static const version = 1;
  static const subjectLength = 32;
  static const signatureLength = 64;
  static const blobLength = 1 + subjectLength + signatureLength;

  /// True when [blob] has the length and the version byte of an endorsement.
  static bool isBlob(Uint8List blob) => blob.length == blobLength && blob[0] == version;

  /// True when [blob] is an endorsement whose subject is [publicKey]. The
  /// device aborts the handshake when the subject is not the key the
  /// handshake proved, so an app stores an endorsement only for its own key.
  static bool isBlobFor(Uint8List blob, Uint8List publicKey) {
    if (!isBlob(blob) || publicKey.length != subjectLength) return false;
    for (var i = 0; i < subjectLength; i++) {
      if (blob[1 + i] != publicKey[i]) return false;
    }
    return true;
  }
}
