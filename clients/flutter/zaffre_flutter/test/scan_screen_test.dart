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
import 'package:zaffre_flutter/domain/rssi_history.dart';
import 'package:zaffre_flutter/ui/rssi_card.dart';
import 'package:zaffre_flutter/ui/screens.dart';
import 'package:zaffre_flutter/ui/view_models.dart';

import 'link_capture_test.dart' show MemoryStore;

/// A scanner whose list a test sets. It creates no peripheral.
final class ListScanner implements BleScanner {
  @override
  List<Advertisement> peripherals = [];

  @override
  List<IdentityKey> identityKeys = const [];

  @override
  bool get isScanning => true;

  @override
  Future<void> start() async {}

  @override
  Stream<ScanEvent> get events => const Stream.empty();

  @override
  Advertisement? current(String id) => peripherals.where((device) => device.id == id).firstOrNull;

  @override
  DateTime? lastSeen(String id) => current(id)?.timestamp;

  @override
  Future<bool> seenSince(String id, DateTime since, Duration timeout) async => false;

  @override
  BlePeripheral createPeripheral(Advertisement advertisement) => throw UnimplementedError();
}

/// The title the device list gives a device of model 1 that advertises
/// [serialNumber]: the product's name, the name ProductConstants.models has
/// for code 1 when it lists the code, and the serial number.
String title(String serialNumber) => [ProductConstants.deviceName, ?ProductConstants.models[1], serialNumber].join(': ');

Advertisement device(String id, String name, int dbm) => Advertisement(
      id: id,
      platformId: id,
      localName: name,
      isConnectable: true,
      isSecured: false,
      model: 1,
      identityTokens: Uint8List(0),
      rssi: Rssi.single(dbm),
      timestamp: DateTime.now(),
    );

/// [ScanScreen] over a [ListScanner]: the signal strength card, and the
/// marker in each row that colours the device's line.
void main() {
  late ListScanner scanner;
  late RegistrationRepository registrations;
  late SelectedDevice selected;
  late ScanViewModel scan;

  setUp(() {
    scanner = ListScanner();
    registrations = RegistrationRepository(MemoryStore(), scanner, () async => Directory.systemTemp);
    selected = SelectedDevice(scanner, registrations);
    scan = ScanViewModel(scanner, selected);
  });

  /// Shows the page and runs the view model's timer once, which lists the
  /// scanner's devices and takes the first readings. [observer] records the
  /// pages that a tap opens.
  Future<void> pumpScreen(WidgetTester tester, {NavigatorObserver? observer}) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<RegistrationRepository>.value(value: registrations),
        ChangeNotifierProvider<SelectedDevice>.value(value: selected),
        ChangeNotifierProvider<ScanViewModel>.value(value: scan),
      ],
      child: MaterialApp(home: const Scaffold(body: ScanScreen()), navigatorObservers: [?observer]),
    ));
    await scan.start();
    await tester.pump(const Duration(milliseconds: 600));
  }

  /// A test of the page. The view model's timer is cancelled when [body]
  /// returns, because a test must end with no timer pending.
  void screenTest(String description, Future<void> Function(WidgetTester tester) body) => testWidgets(description, (tester) async {
        try {
          await body(tester);
        } finally {
          scan.dispose();
        }
      });

  RssiMarker marker(WidgetTester tester, String id) => tester.widget<RssiMarker>(find.byKey(ValueKey('rssi-marker-$id')));

  screenTest('with no device the page shows no signal strength card', (tester) async {
    await pumpScreen(tester);

    expect(find.byKey(const ValueKey('rssi-card')), findsNothing);
    expect(find.text('Scanning for ${ProductConstants.deviceName} devices…'), findsOneWidget);
  });

  screenTest('with a device the card is above the list, with its title and a reading for each device', (tester) async {
    scanner.peripherals = [device('AA:01', '${ProductConstants.deviceName} 7030', -56), device('AA:02', ProductConstants.deviceName, -71)];
    await pumpScreen(tester);

    expect(find.text('Signal strength'), findsOneWidget);
    expect(find.textContaining('RSSI of each device'), findsNothing);
    expect(find.textContaining('Tap the marker'), findsNothing);
    expect(scan.history.devices.keys, unorderedEquals(['AA:01', 'AA:02']));
    expect(scan.history.devices['AA:01']!.single.dbm, -56);

    // The card is not an item of the list, so it stays in place while the
    // list scrolls.
    expect(find.descendant(of: find.byType(ListView), matching: find.byKey(const ValueKey('rssi-card'))), findsNothing);
    final card = tester.getRect(find.byKey(const ValueKey('rssi-card')));
    final row = tester.getRect(find.byKey(const ValueKey('device-row-AA:01')));
    expect(card.bottom, lessThanOrEqualTo(row.top));
    expect(tester.getSize(find.byKey(const ValueKey('rssi-chart'))).height, RssiPainter.height);
  });

  screenTest('the graph prints no device name', (tester) async {
    scanner.peripherals = [device('AA:01', '${ProductConstants.deviceName} 7030', -56)];
    await pumpScreen(tester);

    expect(find.descendant(of: find.byKey(const ValueKey('rssi-card')), matching: find.textContaining('7030')), findsNothing);
  });

  screenTest('a tap on a marker colours the line and the marker, and does not open the device', (tester) async {
    final handle = tester.ensureSemantics();
    scanner.peripherals = [device('AA:01', '${ProductConstants.deviceName} 7030', -56), device('AA:02', '${ProductConstants.deviceName} 7031', -71)];
    await pumpScreen(tester);

    expect(marker(tester, 'AA:02').slot, isNull);
    expect(find.bySemanticsLabel('Colour the line of ${title('7031')}'), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('rssi-marker-AA:02'))), const Size(48, 48));

    await tester.tap(find.byKey(const ValueKey('rssi-marker-AA:02')));
    await tester.pump();

    expect(scan.colours.slotOf('AA:02'), 0);
    expect(marker(tester, 'AA:02').slot, 0);
    expect(marker(tester, 'AA:01').slot, isNull);
    expect(selected.id, isNull);
    expect(find.byKey(const ValueKey('page-title')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('rssi-marker-AA:01')));
    await tester.pump();
    expect(scan.colours.slotOf('AA:01'), 1);

    await tester.tap(find.byKey(const ValueKey('rssi-marker-AA:02')));
    await tester.pump();
    expect(scan.colours.slotOf('AA:02'), isNull);
    expect(scan.colours.slotOf('AA:01'), 1);
    expect(selected.id, isNull);
    handle.dispose();
  });

  screenTest('a coloured marker is a disc in the colour of its slot, and a grey one is a ring', (tester) async {
    scanner.peripherals = [device('AA:01', '${ProductConstants.deviceName} 7030', -56)];
    await pumpScreen(tester);

    BoxDecoration decoration() => tester
        .widget<DecoratedBox>(find.descendant(of: find.byKey(const ValueKey('rssi-marker-AA:01')), matching: find.byType(DecoratedBox)))
        .decoration as BoxDecoration;
    expect(decoration().color, isNull);

    await tester.tap(find.byKey(const ValueKey('rssi-marker-AA:01')));
    await tester.pump();

    expect(decoration().color, rssiSeriesLight[0]);
  });

  screenTest('on a screen under 500 points high the card is the first item of the list', (tester) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    scanner.peripherals = [device('AA:01', '${ProductConstants.deviceName} 7030', -56)];
    await pumpScreen(tester);

    expect(find.descendant(of: find.byType(ListView), matching: find.byKey(const ValueKey('rssi-card'))), findsOneWidget);
  });

  screenTest('the page fits a phone 320 points wide', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    scanner.peripherals = [device('AA:01', ProductConstants.deviceName, -56)];
    await pumpScreen(tester);
    await tester.tap(find.byKey(const ValueKey('rssi-marker-AA:01')));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  Finder summary(String id) => find.byKey(ValueKey('adv-summary-$id'));
  Finder chevron(String id) => find.byKey(ValueKey('adv-toggle-$id'));

  screenTest('a tap on the row body selects the device and opens its page, and does not expand the row', (tester) async {
    final pushes = _PushCounter();
    scanner.peripherals = [device('AA:01', '${ProductConstants.deviceName} 7030', -56), device('AA:02', '${ProductConstants.deviceName} 7031', -71)];
    await pumpScreen(tester, observer: pushes);
    final before = pushes.count;

    await tester.tap(find.text(title('7030')));

    expect(selected.id, 'AA:01');
    expect(pushes.count, before + 1);
    expect(scan.isExpanded('AA:01'), isFalse);
    expect(scan.isExpanded('AA:02'), isFalse);
  });

  screenTest('a tap on the chevron expands and collapses the row, and does not select the device', (tester) async {
    final handle = tester.ensureSemantics();
    final pushes = _PushCounter();
    scanner.peripherals = [device('AA:01', '${ProductConstants.deviceName} 7030', -56), device('AA:02', '${ProductConstants.deviceName} 7031', -71)];
    await pumpScreen(tester, observer: pushes);
    final before = pushes.count;
    expect(summary('AA:02'), findsNothing);
    expect(tester.getSemantics(chevron('AA:02')), isSemantics(label: 'Show advertisement', hasExpandedState: true, isExpanded: false));
    expect(tester.getSize(chevron('AA:02')).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(chevron('AA:02')).height, greaterThanOrEqualTo(44));

    await tester.tap(chevron('AA:02'));
    await tester.pumpAndSettle();

    expect(summary('AA:02'), findsOneWidget);
    expect(summary('AA:01'), findsNothing);
    expect(tester.getSemantics(chevron('AA:02')), isSemantics(label: 'Show advertisement', hasExpandedState: true, isExpanded: true));
    expect(selected.id, isNull);
    expect(pushes.count, before);

    await tester.tap(chevron('AA:02'));
    await tester.pumpAndSettle();
    expect(summary('AA:02'), findsNothing);
    expect(scan.isExpanded('AA:02'), isFalse);
    handle.dispose();
  });

  screenTest('two rows can be expanded at once, and stay expanded when the list is sampled again in another order', (tester) async {
    scanner.peripherals = [device('AA:01', '${ProductConstants.deviceName} 7030', -56), device('AA:02', '${ProductConstants.deviceName} 7031', -71)];
    await pumpScreen(tester);

    await tester.tap(chevron('AA:01'));
    await tester.tap(chevron('AA:02'));
    await tester.pumpAndSettle();
    expect(summary('AA:01'), findsOneWidget);
    expect(summary('AA:02'), findsOneWidget);
    expect(selected.id, isNull);

    // A device that starts to advertise a new name sorts first.
    scanner.peripherals = [device('AA:01', '${ProductConstants.deviceName} 7032', -58), device('AA:02', '${ProductConstants.deviceName} 7031', -70)];
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const ValueKey('device-row-AA:02'))).top, lessThan(tester.getRect(find.byKey(const ValueKey('device-row-AA:01'))).top));
    expect(summary('AA:01'), findsOneWidget);
    expect(summary('AA:02'), findsOneWidget);
  });

  test('the slots have the eight colours of each theme, in order', () {
    int rgb(Color colour) => colour.toARGB32() & 0xFFFFFF;

    expect(rssiSeriesLight.map(rgb), [0x257de0, 0xf47230, 0x00b894, 0xf2a600, 0xee7fac, 0x008a17, 0x6a4ce2, 0xec4647]);
    expect(rssiSeriesDark.map(rgb), [0x338ced, 0xe76624, 0x00a888, 0xd28e05, 0xe24d8b, 0x0aac23, 0x9887ef, 0xeb6263]);
    expect(rssiSeriesLight, hasLength(RssiColours.slots));
    expect(rssiSeriesColours(ThemeData(brightness: Brightness.dark)), rssiSeriesDark);
    expect(rssiSeriesColours(ThemeData()), rssiSeriesLight);
  });
}

/// Counts the pages pushed onto the navigator.
final class _PushCounter extends NavigatorObserver {
  int count = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => count++;
}
