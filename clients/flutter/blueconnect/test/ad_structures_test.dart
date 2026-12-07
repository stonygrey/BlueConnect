// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter_test/flutter_test.dart';

import 'product_bytes.dart';

List<int> hex(String text) {
  final digits = text.replaceAll(' ', '');
  return [for (var i = 0; i < digits.length; i += 2) int.parse(digits.substring(i, i + 2), radix: 16)];
}

/// The advertising data of a kit with both slots pinned: flags, then the
/// manufacturer data, which is the company id, status byte 0x63, format
/// version 1, and the two tokens that the Pixel reported for kit 2233.
final advertisingData = [...hex('020106 15FF'), ...companyIdBytes, ...hex('63018DB2644A7B1A525900F419D53963C5FE')];

/// The scan response outside registration mode: the 128-bit link service UUID.
final scanResponse = [...hex('1107'), ...serviceUuidBytes];

/// The scan response in registration mode: the UUID and the local name "7030".
final registrationScanResponse = [...scanResponse, ...hex('0509 37303330')];

void main() {
  group('parse', () {
    test('the advertising data is a flags structure and a manufacturer data structure', () {
      final result = AdStructures.parse(advertisingData);

      expect(result.structures.map((s) => (s.offset, s.type, s.data.length, s.end)), [(0, 0x01, 1, 3), (3, 0xFF, 20, 25)]);
      expect(result.structures.first.data, [0x06]);
      expect(result.significantLength, 25);
      expect(result.truncatedAt, isNull);
    });

    test('the 18-byte scan response is one UUID structure', () {
      final result = AdStructures.parse(scanResponse);

      expect(result.structures.single.type, 0x07);
      expect(AdStructures.uuid128(result.structures.single.data), BlueConnectConstants.linkServiceUuid);
      expect(result.significantLength, 18);
    });

    test('the 24-byte scan response adds the local name', () {
      final result = AdStructures.parse(registrationScanResponse);

      expect(result.structures.map((s) => (s.offset, s.type)), [(0, 0x07), (18, 0x09)]);
      expect(String.fromCharCodes(result.structures[1].data), '7030');
      expect(result.significantLength, 24);
    });

    test('a zero length byte ends the significant part', () {
      final result = AdStructures.parse([...advertisingData, ...scanResponse, ...List.filled(19, 0)]);

      expect(result.structures, hasLength(3));
      expect(result.significantLength, 43);
      expect(result.truncatedAt, isNull);
    });

    test('a structure that runs past the end is not returned, and its offset is recorded', () {
      final result = AdStructures.parse([...hex('020106'), 0x05, 0x09, 0x37]);

      expect(result.structures.single.type, 0x01);
      expect(result.truncatedAt, 3);
      expect(result.significantLength, 3);
    });

    test('empty input has no structures', () {
      final result = AdStructures.parse(const []);

      expect(result.structures, isEmpty);
      expect(result.significantLength, 0);
      expect(result.truncatedAt, isNull);
    });
  });

  test('companyId is little-endian', () {
    expect(AdStructures.companyId([0x59, 0x00, 0x01]), 0x0059);
    expect(AdStructures.companyId([0xFF]), isNull);
  });

  test('uuid128 is the 16 bytes from last to first', () {
    expect(AdStructures.uuid128(hex('9ECADC240EE5A9E093F3A3B50100406E')), '6E400001-B5A3-F393-E0A9-E50E24DCCA9E');
    expect(AdStructures.uuid128(hex('0100406E')), isNull);
  });
}
