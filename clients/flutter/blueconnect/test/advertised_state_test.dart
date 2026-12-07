// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter_test/flutter_test.dart';

import 'product_bytes.dart';

void main() {
  /// Manufacturer data after the company id: the status byte, format version
  /// 1, and 16 bytes of tokens.
  List<int> payload(int status) => [status, 0x01, ...List.generate(16, (i) => i)];

  test('0x22 is model 1 with the high slot pinned and the low slot empty', () {
    final state = AdvertisedState.parse(payload(0x22))!;

    expect(state.model, 1);
    expect(state.reserved, 0);
    expect(state.highPinned, isTrue);
    expect(state.lowPinned, isFalse);
    expect(state.isSecured, isTrue);
    expect(state.status, 0x22);
    expect(state.formatVersion, 1);
    expect(state.identityTokens, List.generate(16, (i) => i));
  });

  test('0x63 is model 3 with both slots pinned', () {
    final state = AdvertisedState.parse(payload(0x63))!;

    expect(state.model, 3);
    expect(state.reserved, 0);
    expect(state.highPinned, isTrue);
    expect(state.lowPinned, isTrue);
  });

  test('0x1C sets every reserved bit', () {
    final state = AdvertisedState.parse(payload(0x1C))!;

    expect(state.reserved, 7);
    expect(state.model, 0);
    expect(state.isSecured, isFalse);
  });

  test('0x00 states no model and pins no slot', () {
    final state = AdvertisedState.parse(payload(0x00))!;

    expect(state.model, 0);
    expect(state.reserved, 0);
    expect(state.lowPinned, isFalse);
    expect(state.highPinned, isFalse);
  });

  test('a status byte alone has no format version and no tokens', () {
    final state = AdvertisedState.parse([0x22])!;

    expect(state.formatVersion, isNull);
    expect(state.identityTokens, isEmpty);
    expect(AdvertisedState.parse(const []), isNull);
  });

  test('manufacturer data decodes after the company id', () {
    final data = [...companyIdBytes, ...payload(0x42)];

    expect(AdStructures.companyId(data), BlueConnectConstants.manufacturerCompanyId);
    expect(AdvertisedState.parse(data.sublist(2))!.model, 2);
  });
}
