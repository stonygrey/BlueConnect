// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:io';
import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:zaffre_flutter/data/registration_repository.dart';
import 'package:zaffre_flutter/data/selected_device.dart';
import 'package:zaffre_flutter/domain/advertisement_text.dart';
import 'package:zaffre_flutter/ui/advertisement_screens.dart';
import 'package:zaffre_flutter/ui/view_models.dart';

import 'link_capture_test.dart' show MemoryStore;
import 'scan_screen_test.dart' show ListScanner;

final now = DateTime.utc(2026, 12, 2, 12);

Uint8List hex(String text) =>
    Uint8List.fromList([for (var i = 0; i < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16)]);

/// [ProductConstants.manufacturerCompanyId] as the two bytes at the start of
/// manufacturer data, low byte first.
const companyIdBytes = [ProductConstants.manufacturerCompanyId & 0xFF, ProductConstants.manufacturerCompanyId >> 8];

/// [ProductConstants.serviceUuid] as the 16 bytes of a 128-bit service UUID
/// structure, which are the bytes of the string from last to first.
final serviceUuidBytes = () {
  final digits = ProductConstants.serviceUuid.replaceAll('-', '');
  return [for (var i = digits.length - 2; i >= 0; i -= 2) int.parse(digits.substring(i, i + 2), radix: 16)];
}();

/// The company id as ManufacturerCard.companyId states it: "0x" and four
/// upper-case hex digits.
final companyIdText = '0x${ProductConstants.manufacturerCompanyId.toRadixString(16).padLeft(4, '0').toUpperCase()}';

/// [bytes] as the hex text states them: two upper-case digits for each byte,
/// separated by spaces.
String spaced(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');

/// The model code, then a comma and the name ProductConstants.models has for
/// the code, as the Model row states them. A code that the table does not
/// list is the code alone.
String modelText(int code) => switch (ProductConstants.models[code]) {
  null => '$code',
  final name => '$code, $name',
};

/// The advertising data and scan response of a kit of model 1 with serial
/// number 7030 and the high slot pinned, in registration mode, as
/// AndroidScanner splits them. The advertising data is the flags and the
/// manufacturer data: the company id, status byte 0x22, format version 1, and
/// two tokens. The scan response is the link service UUID and the local name.
final advertisingData = Uint8List.fromList([
  ...hex('02010615FF'),
  ...companyIdBytes,
  ...hex('22019C4E07D251A83FE60B77C15D28E4901A'),
]);
final scanResponse = Uint8List.fromList([...hex('1107'), ...serviceUuidBytes, ...hex('050937303330')]);

/// The manufacturer data of [advertisingData] with the company id, as
/// CoreBluetooth reports it.
final manufacturerData = advertisingData.sublist(5, 25);

/// The details AndroidScanner reports, the parsed fields CoreBluetoothScanner
/// reports, or none.
enum Details { android, apple, none }

Advertisement advertisement({
  PacketDetails? details,
  Details kind = Details.android,
  String localName = '${ProductConstants.deviceName} 7030',
  bool lowMatches = false,
  bool highMatches = true,
  int? status = 0x22,
  Duration? interval = const Duration(milliseconds: 105),
  String platformId = '5C:3A:91:E2:0B:47',
}) => Advertisement(
  id: 'AEFFF50F7461F6BC',
  platformId: platformId,
  localName: localName,
  isConnectable: true,
  isSecured: true,
  model: 1,
  identityTokens: Uint8List(16),
  rssi: const Rssi(-56, -71, -49),
  timestamp: now.subtract(const Duration(milliseconds: 100)),
  status: status,
  formatVersion: 1,
  packetCount: 1284,
  firstSeen: now.subtract(const Duration(minutes: 2, seconds: 14)),
  addressSince: now.subtract(const Duration(minutes: 2, seconds: 14)),
  addressesSeen: 4,
  interval: interval,
  lowTokenMatches: lowMatches,
  highTokenMatches: highMatches,
  details:
      details ??
      switch (kind) {
        Details.android => PacketDetails(
          advertisingData: advertisingData,
          scanResponse: scanResponse,
          isLegacy: true,
          primaryPhy: 1,
          reportsTxPower: true,
          addressType: AddressType.random,
        ),
        Details.apple => PacketDetails(
          parsedFields: ParsedAdvertisementFields(
            manufacturerData: manufacturerData,
            serviceUuids: const [BlueConnectConstants.linkServiceUuid],
            localName: '7030',
          ),
        ),
        Details.none => null,
      },
);

AdvertisementText android(Advertisement a) => AdvertisementText(a, now: now, hasAddress: true);

void main() {
  test('the selected row on Android has every row the Kotlin app shows', () {
    expect(android(advertisement()).summary().map((r) => r.toString()), [
      'Address: 5C:3A:91:E2:0B:47',
      'Address type: Resolvable private',
      'Address age: 2 min 14 s',
      'Recognized by: High',
      'Model: ${modelText(1)}',
      'Slots pinned: High',
      'Registration mode: On',
      'Packet: ADV_IND, connectable, LE 1M',
      'Interval: 105 ms',
      'RSSI: -56 dBm (-71 to -49)',
    ]);
  });

  test('the selected row on iOS has the identifier and no PDU type', () {
    final rows = AdvertisementText(
      advertisement(kind: Details.apple, localName: ProductConstants.deviceName, interval: null),
      now: now,
      hasAddress: false,
    ).summary();

    expect(rows.first.label, 'Identifier');
    expect(rows.map((r) => r.label), isNot(contains('Interval')));
    expect(rows.map((r) => r.label), isNot(contains('Address type')));
    expect(rows.singleWhere((r) => r.label == 'Registration mode').value, 'Off');
    expect(rows.singleWhere((r) => r.label == 'Packet').value, 'connectable');
  });

  test('the Reception and Identity sections', () {
    final text = android(advertisement());

    expect(text.reception().map((r) => r.toString()), [
      'RSSI: -56 dBm (-71 to -49)',
      'Interval: 105 ms',
      'Packets: 1,284 in 2 min 14 s',
      'Last packet: 0.1 s',
      'PDU type: ADV_IND, legacy',
      'Connectable: Yes',
      'PHY: LE 1M',
      'TX power: None',
    ]);
    expect(text.identity().map((r) => r.toString()), [
      'Device id: AEFFF50F7461F6BC',
      'Recognized by: High',
      'Address: 5C:3A:91:E2:0B:47',
      'Address type: Resolvable private',
      'Address age: 2 min 14 s',
      'Addresses seen: 4',
    ]);
  });

  test('a platform that reports no details gives no PDU type, PHY, TX power or payloads', () {
    final text = android(advertisement(kind: Details.none));

    expect(text.reception().map((r) => r.label), ['RSSI', 'Interval', 'Packets', 'Last packet', 'Connectable']);
    expect(text.payloads(), isEmpty);
    expect(text.fieldCards(), isEmpty);
  });

  test('TX power comes from the controller, else the TX Power Level structure', () {
    expect(android(advertisement(details: const PacketDetails(txPower: -8))).txPower, '-8 dBm');
    expect(android(advertisement(details: PacketDetails(advertisingData: hex('020AF8')))).txPower, '-8 dBm');
    expect(
      android(advertisement(details: const PacketDetails(parsedFields: ParsedAdvertisementFields(txPowerLevel: 4))))
          .txPower,
      '4 dBm',
    );
    expect(android(advertisement(details: const PacketDetails())).txPower, isNull);
  });

  group('the Address type row', () {
    String? type(String platformId, AddressType? reported, {bool hasAddress = true}) => AdvertisementText(
      advertisement(
        platformId: platformId,
        details: PacketDetails(advertisingData: advertisingData, isLegacy: true, addressType: reported),
      ),
      now: now,
      hasAddress: hasAddress,
    ).addressType;

    test('decodes the top two bits of a reported random address', () {
      expect(type('5C:3A:91:E2:0B:47', AddressType.random), 'Resolvable private');
      expect(type('DC:3A:91:E2:0B:47', AddressType.random), 'Static random');
      expect(type('1C:3A:91:E2:0B:47', AddressType.random), 'Non-resolvable private');
      expect(type('9C:3A:91:E2:0B:47', AddressType.random), 'Reserved');
    });

    test('is "Public" for a reported public address, whatever its top bits', () {
      expect(type('DC:3A:91:E2:0B:47', AddressType.public), 'Public');
    });

    test('is absent when the platform reports no type or the id is not an address', () {
      expect(type('5C:3A:91:E2:0B:47', null), isNull);
      expect(type('5C:3A:91:E2:0B:47', AddressType.random, hasAddress: false), isNull);
    });
  });

  test('each byte is coloured by its field', () {
    final [ad, sr] = android(advertisement()).payloads();

    expect(ad.size, '25 of 31 bytes');
    expect(ad.cells, 31);
    expect(ad.roles.take(9), [
      ByteRole.header,
      ByteRole.header,
      ByteRole.flags,
      ByteRole.header,
      ByteRole.header,
      ByteRole.company,
      ByteRole.company,
      ByteRole.status,
      ByteRole.version,
    ]);
    expect(ad.roles[24], ByteRole.highToken);
    expect(ad.roles[25], ByteRole.unused);
    expect(ad.legend.map((e) => e.offsets), ['0–1, 3–4', '2', '5–6', '7', '8', '9–16', '17–24', '25–30']);
    expect(ad.legend.map((e) => e.label), [
      'Length and type',
      'Flags',
      'Company id',
      'Status',
      'Format version',
      'Low token',
      'High token',
      'Unused',
    ]);
    expect(sr.legend.singleWhere((e) => e.role == ByteRole.name).label, 'Local name');
    expect(sr.size, '24 of 31 bytes');
  });

  test('the manufacturer data structure decodes the status byte and both tokens', () {
    final card = android(advertisement()).payloads()[0].structures[1] as ManufacturerCard;

    expect(card.position, 'type 0xFF, bytes 3–24');
    expect(card.companyId, companyIdText);
    expect(card.companyRange, 'bytes 5–6');
    expect(card.statusRange, 'byte 7');
    expect(card.status!.hex, '0x22');
    expect(card.status!.bits, [0, 0, 1, 0, 0, 0, 1, 0]);
    expect(card.status!.rows.map((r) => r.toString()), [
      'Bits 7–5: Model ${modelText(1)}',
      'Bits 4–2: Reserved, 0',
      'Bit 1: High pinned',
      'Bit 0: Low empty',
    ]);
    expect(card.formatVersion, '1');
    expect(card.tokens.map((t) => (t.title, t.nonce, t.tag, t.verdict, t.range)), [
      ('Low-slot token', '9C 4E 07 D2', '51 A8 3F E6', 'No match', 'bytes 9–16'),
      ('High-slot token', '0B 77 C1 5D', '28 E4 90 1A', 'Match', 'bytes 17–24'),
    ]);
    expect(card.rest, isNull);
  });

  test('the flags and the scan response structures', () {
    final [ad, sr] = android(advertisement()).payloads();
    final flags = ad.structures[0] as FlagsCard;
    expect(flags.bits, ['Bit 1: LE General Discoverable', 'Bit 2: BR/EDR not supported']);
    expect(flags.position, 'type 0x01, bytes 0–2');

    final uuids = sr.structures[0] as ValuesCard;
    expect(uuids.values, [ProductConstants.serviceUuid]);
    expect(sr.structures[1].position, 'type 0x09, bytes 18–23');
    expect((sr.structures[1] as ValuesCard).values, ['7030']);
  });

  test('a joined record is one payload', () {
    final joined = android(advertisement(details: PacketDetails(joinedRecord: advertisingData, isLegacy: true)))
        .payloads()
        .single;

    expect(joined.title, 'Advertising data and scan response');
    expect(joined.size, '25 bytes');
    expect(joined.cells, 25);
  });

  test('the hex text and the shared file name', () {
    final text = AdvertisementText.hex(android(advertisement()).payloads());

    expect(text, startsWith('Advertising data (25 bytes): 02 01 06 15 FF ${spaced(companyIdBytes)} 22 01'));
    expect(text, contains('\nScan response (24 bytes): 11 07 ${spaced(serviceUuidBytes)} 05 09'));
    expect(AdvertisementText.fileName(DateTime(2026, 12, 2, 14, 15)), 'zaffre-advertisement-20261202-141500.txt');
  });

  test('the parsed fields on iOS are cards', () {
    final cards = AdvertisementText(advertisement(kind: Details.apple), now: now, hasAddress: false).fieldCards();

    final manufacturer = cards[0] as ManufacturerCard;
    expect(manufacturer.status!.hex, '0x22');
    expect(manufacturer.tokens[1].verdict, 'Match');
    expect(manufacturer.tokens[1].range, isNull);
    expect((cards[1] as ValuesCard).values, [BlueConnectConstants.linkServiceUuid]);
    expect((cards[2] as ValuesCard).title, 'Local name');
  });

  test('manufacturer data of another company or length is the company id and hex', () {
    final text = android(advertisement());

    final other = text.manufacturerCard([0x59, 0x00, 0x01, 0x02]);
    expect((other.companyId, other.rest, other.status), ('0x0059', '01 02', null));
    final short = text.manufacturerCard([...companyIdBytes, 0x22]);
    expect((short.companyId, short.rest), (companyIdText, '22'));
  });

  test('model, slot and recognition text', () {
    for (final MapEntry(key: code, value: name) in ProductConstants.models.entries) {
      expect(AdvertisementText.modelText(code), '$code, $name');
    }
    for (var code = 0; code < 8; code++) {
      if (!ProductConstants.models.containsKey(code)) expect(AdvertisementText.modelText(code), '$code');
    }
    expect(AdvertisementText.slotsPinned(0x63), 'High, low');
    expect(AdvertisementText.slotsPinned(0x21), 'Low');
    expect(AdvertisementText.slotsPinned(0x00), 'None');
    expect(android(advertisement(highMatches: false)).recognizedBy, 'None');
    expect(android(advertisement(lowMatches: true)).recognizedBy, 'High, low');
    expect(AdvertisementText.statusText(0x1C).rows[1].value, 'Reserved, 7');
  });

  test('durations and counts', () {
    expect(AdvertisementText.duration(const Duration(seconds: 45)), '45 s');
    expect(AdvertisementText.duration(const Duration(minutes: 2, seconds: 14)), '2 min 14 s');
    expect(AdvertisementText.duration(const Duration(hours: 1, minutes: 3, seconds: 9)), '1 h 3 min');
    expect(AdvertisementText.grouped(1284), '1,284');
    expect(AdvertisementText.grouped(1234567), '1,234,567');
  });

  /// The Advertisement screen of [device] on a phone 320 points wide.
  Future<ScanViewModel> pumpScreen(WidgetTester tester, Advertisement device, {bool raw = false}) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final scanner = ListScanner()..peripherals = [device];
    final registrations = RegistrationRepository(MemoryStore(), scanner, () async => Directory.systemTemp);
    final selected = SelectedDevice(scanner, registrations)..select(device.id, device.localName);
    final scan = ScanViewModel(scanner, selected);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<RegistrationRepository>.value(value: registrations),
          ChangeNotifierProvider<SelectedDevice>.value(value: selected),
          ChangeNotifierProvider<ScanViewModel>.value(value: scan),
        ],
        child: MaterialApp(home: AdvertisementScreen(device.id, raw: raw)),
      ),
    );
    await scan.start();
    await tester.pump(const Duration(milliseconds: 600));
    return scan;
  }

  testWidgets('the decoded screen fits a phone 320 points wide', (tester) async {
    final scan = await pumpScreen(tester, advertisement());
    try {
      expect(tester.takeException(), isNull);
      expect(find.text('Reception'), findsOneWidget);
      expect(find.byKey(const ValueKey('adv-view-decoded')), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('status-hex')), 200);
      expect(find.text('0x22'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      scan.dispose();
    }
  });

  testWidgets('the Raw screen shows a byte grid for each payload', (tester) async {
    final scan = await pumpScreen(tester, advertisement(), raw: true);
    try {
      final grids = find.byKey(const ValueKey('adv-grid'));
      expect(grids, findsWidgets);
      expect(
        find.descendant(of: grids.first, matching: find.text('1A')),
        findsNWidgets(advertisingData.where((b) => b == 0x1A).length),
      );
      await tester.scrollUntilVisible(find.text('Scan response'), 200);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('adv-copy')), 200);
      expect(find.byKey(const ValueKey('adv-share')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(find.byKey(const ValueKey('adv-view-decoded')), -200);
      await tester.tap(find.byKey(const ValueKey('adv-view-decoded')));
      await tester.pump();
      expect(find.byKey(const ValueKey('adv-grid')), findsNothing);
    } finally {
      scan.dispose();
    }
  });

  testWidgets('without bytes the screen has no Raw switch', (tester) async {
    final scan = await pumpScreen(tester, advertisement(kind: Details.apple));
    try {
      expect(find.byKey(const ValueKey('adv-view-raw')), findsNothing);
      await tester.scrollUntilVisible(find.text('Advertised fields'), 200);
      expect(tester.takeException(), isNull);
    } finally {
      scan.dispose();
    }
  });
}
