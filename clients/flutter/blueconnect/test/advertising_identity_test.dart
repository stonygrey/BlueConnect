// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:math';
import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(String hex) =>
    Uint8List.fromList([for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);

String hex(List<int> data) => data.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

Uint8List random(int length) {
  final source = Random.secure();
  return Uint8List.fromList(List.generate(length, (_) => source.nextInt(256)));
}

void main() {
  final nonce = Uint8List.fromList([0x10, 0x20, 0x30, 0x40]);
  const tokenLength = BlueConnectConstants.identityTokenLength;
  // The RFC 7748 section 6.1 key pairs.
  final alicePrivate = bytes('77076D0A7318A57D3C16C17251B26645DF4C2F87EBC0992AB177FBA51DB92C2A');
  final alicePublic = bytes('8520F0098930A754748B7DDCB43EF75A0DBF3A0D26381AF4EBA4A98EAA9B4E6A');
  final bobPrivate = bytes('5DAB087E624A8A4B79E17F8B83800EE66F3BB1292618B6FD1C2F8B27FF88E0EB');
  final bobPublic = bytes('DE9EDB7D7B7DC1B4D35B61C2ECE435373F8343C85B78674DADFC7E146F882B4F');

  test('the client and the device derive the same key from opposite halves of the registration', () async {
    final clientKey = await AdvertisingIdentity.deriveKey(alicePrivate, bobPublic);
    final deviceKey = await AdvertisingIdentity.deriveKey(bobPrivate, alicePublic);
    expect(clientKey, isNotNull);
    expect(clientKey, deviceKey);
  });

  // The firmware computes the same bytes in C. A change to the HKDF inputs
  // or to the token layout fails this test.
  test('the key and the token match the fixed vector', () async {
    final key = (await AdvertisingIdentity.deriveKey(alicePrivate, bobPublic))!;
    expect(hex(key), '3DE8821907D628A2449FF0D9A476D55F2C2D68EB92610E60A1260AB72953589C');
    expect(hex(AdvertisingIdentity.createToken(key, nonce)), '1020304023EB49BE');
  });

  test('an all-zero peer key is refused', () async {
    expect(await AdvertisingIdentity.deriveKey(alicePrivate, Uint8List(32)), isNull);
  });

  test('a token in the low slot matches low and not high', () {
    final key = random(32);
    final tokens = Uint8List.fromList([...AdvertisingIdentity.createToken(key, nonce), ...random(tokenLength)]);
    expect(IdentityKey('', 0, key).matches(tokens), isTrue);
    expect(IdentityKey('', 1, key).matches(tokens), isFalse);
  });

  test('a token from another registration does not match', () {
    final tokens = Uint8List.fromList([...Uint8List(tokenLength), ...AdvertisingIdentity.createToken(random(32), nonce)]);
    expect(IdentityKey('', 1, random(32)).matches(tokens), isFalse);
  });

  test('an advertisement without tokens matches nothing', () {
    expect(IdentityKey('', 0, random(32)).matches(Uint8List(0)), isFalse);
  });

  test('a version 1 payload parses into the status and both tokens', () {
    final payload = Uint8List.fromList(List.generate(2 + 2 * tokenLength, (i) => i));
    payload[0] = BlueConnectConstants.highPrivilegeRegisteredFlag;
    payload[1] = BlueConnectConstants.advertisementFormatVersion;
    final state = AdvertisedState.parse(payload)!;
    expect(state.isSecured, isTrue);
    expect(state.identityTokens, payload.sublist(2));
  });

  // The status byte of a firmware without tokens still parses.
  test('a status byte alone parses into the status and no tokens', () {
    final state = AdvertisedState.parse([0])!;
    expect(state.isSecured, isFalse);
    expect(state.identityTokens, isEmpty);
    expect(AdvertisedState.parse(const []), isNull);
  });

  // The model code is bits 7 to 5 of the status byte, and the registration state is
  // bits 0 and 1. Each is read without regard to the other.
  test('the model code parses with each slot state', () {
    const cases = [
      (0x00, 0, false), (0x01, 0, true), (0x02, 0, true), (0x03, 0, true),
      (0x20, 1, false), (0x41, 2, true), (0x62, 3, true), (0xE3, 7, true),
    ];
    for (final (status, model, secured) in cases) {
      final state = AdvertisedState.parse([status, BlueConnectConstants.advertisementFormatVersion])!;
      expect(state.model, model, reason: 'status $status');
      expect(state.isSecured, secured, reason: 'status $status');
    }
  });

  // Bits 4 to 2 of the status byte are reserved.
  test('the reserved status bits change neither the model code nor the registration state', () {
    const cases = [(0x1C, 0, false), (0x5D, 2, true), (0x7C, 3, false)];
    for (final (status, model, secured) in cases) {
      final state = AdvertisedState.parse([status, BlueConnectConstants.advertisementFormatVersion])!;
      expect(state.model, model, reason: 'status $status');
      expect(state.isSecured, secured, reason: 'status $status');
    }
  });

  test('the device id comes from the device public key', () {
    final id = AdvertisingIdentity.deviceId(bobPublic);
    expect(id.length, 16);
    expect(id, AdvertisingIdentity.deviceId(bobPublic));
    expect(id, isNot(AdvertisingIdentity.deviceId(alicePublic)));
  });
}
