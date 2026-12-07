// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart' as dh;

import '../abstractions/blueconnect_options.dart';
import 'link_protocol.dart';

/// What a scanner needs to recognize one registered device: the token key for one
/// privilege slot, and the id to list the device under. A client registered in both
/// slots gives the scanner two keys with the same id.
final class IdentityKey {
  const IdentityKey(this.deviceId, this.slot, this.key);

  /// The id the scanner gives the device at every address.
  final String deviceId;

  /// The slot of the advertised tokens the key belongs to: 0 for low, 1 for high.
  final int slot;

  /// The token key. It verifies tokens and cannot open a session.
  final Uint8List key;

  /// True when the advertised tokens carry a valid token for this key in its
  /// slot. A match is a hint, because a recorded advertisement can be
  /// replayed. The link handshake authenticates the device.
  bool matches(Uint8List identityTokens) {
    const length = BlueConnectConstants.identityTokenLength;
    final offset = slot * length;
    if (slot < 0 || identityTokens.length < offset + length) return false;
    final token = identityTokens.sublist(offset, offset + length);
    final expected =
        AdvertisingIdentity.createToken(key, token.sublist(0, BlueConnectConstants.identityTokenNonceLength));
    // Every byte is compared, so the time taken does not depend on where the
    // first difference is.
    var difference = 0;
    for (var i = 0; i < length; i++) {
      difference |= expected[i] ^ token[i];
    }
    return difference == 0;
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
abstract final class AdvertisingIdentity {
  static final _info = ascii.encode('BlueConnectAdv/1');

  /// Derives the token key for one registration from this client's private key and
  /// the device's public key. Completes with null when the peer key is not a
  /// usable X25519 public key, such as a low-order point.
  static Future<Uint8List?> deriveKey(Uint8List privateKey, Uint8List peerPublicKey) async {
    if (privateKey.length != LinkProtocol.keyLength || peerPublicKey.length != LinkProtocol.keyLength) {
      return null;
    }
    final List<int> shared;
    try {
      final x25519 = dh.X25519();
      final keyPair = await x25519.newKeyPairFromSeed(privateKey);
      final secret = await x25519.sharedSecretKey(
        keyPair: keyPair,
        remotePublicKey: dh.SimplePublicKey(peerPublicKey, type: dh.KeyPairType.x25519),
      );
      shared = await secret.extractBytes();
    } on Exception {
      return null;
    } on ArgumentError {
      return null;
    }
    if (shared.every((b) => b == 0)) return null;
    // HKDF with no salt: extract under a key of 32 zero bytes, then one
    // block of expand, which is the 32 bytes wanted.
    final prk = hash.Hmac(hash.sha256, Uint8List(32)).convert(shared).bytes;
    return Uint8List.fromList(hash.Hmac(hash.sha256, prk).convert([..._info, 1]).bytes);
  }

  /// The id a scanner gives a recognized device: the first eight bytes of the
  /// SHA-256 of the device's public key, in upper-case hex. It is the same for
  /// every client and both tiers.
  static String deviceId(Uint8List devicePublicKey) => hash.sha256
      .convert(devicePublicKey)
      .bytes
      .take(8)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();

  /// The token a device holding [key] advertises for [nonce]: the nonce,
  /// then the first four bytes of HMAC-SHA256 of the nonce.
  static Uint8List createToken(Uint8List key, Uint8List nonce) => Uint8List.fromList([
        ...nonce,
        ...hash.Hmac(hash.sha256, key).convert(nonce).bytes.take(BlueConnectConstants.identityTokenTagLength),
      ]);
}
