// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List key(int first) => Uint8List.fromList(List.generate(ClientEndorsement.subjectLength, (i) => (first + i) & 0xFF));

Uint8List endorsement(Uint8List publicKey) =>
    Uint8List.fromList([ClientEndorsement.version, ...publicKey, ...List.filled(ClientEndorsement.signatureLength, 0xA5)]);

void main() {
  test('a blob is 97 bytes and starts with the version byte', () {
    final blob = endorsement(key(1));
    expect(blob.length, 97);
    expect(ClientEndorsement.isBlob(blob), isTrue);
    expect(ClientEndorsement.isBlob(Uint8List(40)), isFalse);
    expect(ClientEndorsement.isBlob(Uint8List(97)), isFalse);
  });

  test('an endorsement for another key is not one for this key', () {
    final blob = endorsement(key(1));
    expect(ClientEndorsement.isBlobFor(blob, key(1)), isTrue);
    expect(ClientEndorsement.isBlobFor(blob, key(2)), isFalse);
  });

  test('message 3 with an endorsement is 161 bytes', () {
    expect(SecureLink.handshakeMessage3EndorsedLength, 161);
  });
}
