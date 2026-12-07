// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation

/// What a scanner needs to recognize one registered device: the token key for one
/// privilege slot, and the id to list the device under. A client registered in both
/// slots gives the scanner two keys with the same id.
public struct IdentityKey: Sendable, Equatable {
    /// The id the scanner gives the device at every address.
    public let deviceId: String
    /// The slot of the advertised tokens the key belongs to: 0 for low, 1 for high.
    public let slot: Int
    /// The token key. It verifies tokens and cannot open a session.
    public let key: Data

    public init(deviceId: String, slot: Int, key: Data) {
        self.deviceId = deviceId
        self.slot = slot
        self.key = key
    }

    /// True when the advertised tokens carry a valid token for this key in
    /// its slot. A match is a hint, because a recorded advertisement can be
    /// replayed. The link handshake authenticates the device.
    public func matches(_ identityTokens: Data) -> Bool {
        let length = BlueConnectConstants.identityTokenLength
        let tokens = [UInt8](identityTokens)
        let offset = slot * length
        guard slot >= 0, tokens.count >= offset + length else { return false }
        let token = tokens[offset..<(offset + length)]
        let nonce = Data(token.prefix(BlueConnectConstants.identityTokenNonceLength))
        let expected = AdvertisingIdentity.createToken(key: key, nonce: nonce)
        // Every byte is compared, so the time taken does not depend on
        // where the first difference is.
        var difference: UInt8 = 0
        for (x, y) in zip(expected, token) {
            difference |= x ^ y
        }
        return difference == 0
    }
}

/// Recognizes a registered device from its advertisement. The device's address
/// changes and no bond exists to resolve it. The manufacturer data carries one
/// token per privilege slot: a nonce and a truncated HMAC of it, redrawn with
/// every address.
///
/// The HMAC key is HKDF-SHA256 (no salt, info `BlueConnectAdv/1`) of the X25519
/// shared secret between this client's static key and the device's. Both sides
/// can compute it once they have pinned each other.
///
/// The firmware computes the same bytes in `link_adv_tokens`.
public enum AdvertisingIdentity {
    private static let info = Data("BlueConnectAdv/1".utf8)

    /// Derives the token key for one registration. Returns nil when the peer key
    /// is not a usable X25519 public key (e.g. a low-order point), which the
    /// device refuses in the same way.
    public static func deriveKey(identity: LinkIdentity, peerPublicKey: Data) -> Data? {
        guard
            peerPublicKey.count == LinkProtocol.keyLength,
            let privateKey = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: identity.privateKey),
            let publicKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey),
            let shared = try? privateKey.sharedSecretFromKeyAgreement(with: publicKey)
        else {
            return nil
        }
        let key = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(), sharedInfo: info, outputByteCount: LinkProtocol.keyLength)
        return key.withUnsafeBytes { Data($0) }
    }

    /// The id a scanner gives a recognized device: the first eight bytes of the
    /// SHA-256 of the device's public key, in upper-case hex. It is the same
    /// for every client and both tiers.
    public static func deviceId(_ devicePublicKey: Data) -> String {
        SHA256.hash(data: devicePublicKey).prefix(8).map { String(format: "%02X", $0) }.joined()
    }

    /// The token a device holding `key` advertises for `nonce`: the nonce,
    /// then the first four bytes of HMAC-SHA256 of the nonce.
    public static func createToken(key: Data, nonce: Data) -> Data {
        let mac = HMAC<SHA256>.authenticationCode(for: nonce, using: SymmetricKey(data: key))
        return nonce + Data(mac.prefix(BlueConnectConstants.identityTokenTagLength))
    }
}
