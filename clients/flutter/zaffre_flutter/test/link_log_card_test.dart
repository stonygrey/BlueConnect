// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:zaffre_flutter/domain/link_capture.dart';
import 'package:zaffre_flutter/domain/toasts.dart';
import 'package:zaffre_flutter/ui/link_log_card.dart';

import 'link_capture_test.dart' show MemorySettings;

/// [LinkLogCard] over a [LinkCapture] that a test feeds. Export is not
/// tapped, because the share sheet is a platform plugin.
void main() {
  late StreamController<IoLine> feed;
  late LinkCapture capture;

  setUp(() {
    feed = StreamController<IoLine>.broadcast();
    capture = LinkCapture(feed.stream, ValueNotifier(const BlueConnectOptions()), MemorySettings());
  });

  tearDown(() async {
    capture.dispose();
    await feed.close();
  });

  Future<void> pumpCard(WidgetTester tester) => tester.pumpWidget(MultiProvider(
        providers: [
          Provider<Toasts>.value(value: Toasts()),
          ChangeNotifierProvider<LinkCapture>.value(value: capture),
        ],
        child: const MaterialApp(home: Scaffold(body: LinkLogCard())),
      ));

  Future<void> log(WidgetTester tester, int count) async {
    for (var i = 0; i < count; i++) {
      feed.add(IoLine(DateTime.now(), IoLog.message('write', 0x02, Uint8List(2000))));
    }
    await tester.pump();
    await tester.pump();
  }

  bool enabled(WidgetTester tester, String key) => tester.widget<OutlinedButton>(find.byKey(ValueKey(key))).onPressed != null;

  String usage(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('link-log-usage'))).data!;

  testWidgets('an empty log shows On and 8 MB, and Export and Clear are disabled', (tester) async {
    await pumpCard(tester);

    expect(find.text('Link log'), findsOneWidget);
    expect(find.text('On'), findsOneWidget);
    expect(find.text('Keeps the most recent traffic of every device, with requests and responses decrypted.'), findsOneWidget);
    expect(tester.widget<Switch>(find.byKey(const ValueKey('link-log-enabled'))).value, isTrue);
    expect(usage(tester), '0 KB of 8 MB used, 0 lines');
    expect(tester.widget<DropdownButton<int>>(find.byKey(const ValueKey('link-log-size'))).value, 8 * 1024 * 1024);
    expect(find.text('8 MB'), findsOneWidget);
    expect(enabled(tester, 'link-log-export'), isFalse);
    expect(enabled(tester, 'link-log-clear'), isFalse);
  });

  testWidgets('a line enables Export and Clear, and Clear empties the log', (tester) async {
    await pumpCard(tester);
    await log(tester, 3);

    expect(usage(tester), '12 KB of 8 MB used, 3 lines');
    expect(enabled(tester, 'link-log-export'), isTrue);
    expect(enabled(tester, 'link-log-clear'), isTrue);

    await tester.tap(find.byKey(const ValueKey('link-log-clear')));
    await tester.pump();

    expect(capture.lineCount, 0);
    expect(usage(tester), '0 KB of 8 MB used, 0 lines');
    expect(enabled(tester, 'link-log-export'), isFalse);
    expect(enabled(tester, 'link-log-clear'), isFalse);
  });

  testWidgets('the switch turns the capture off, and no line is added while it is off', (tester) async {
    await pumpCard(tester);
    await log(tester, 1);

    await tester.tap(find.byKey(const ValueKey('link-log-enabled')));
    await tester.pump();

    expect(capture.isEnabled, isFalse);
    expect(tester.widget<Switch>(find.byKey(const ValueKey('link-log-enabled'))).value, isFalse);
    expect(find.text('Off'), findsOneWidget);
    expect(find.text('On'), findsNothing);

    await log(tester, 2);

    expect(usage(tester), '4 KB of 8 MB used, 1 line');
    expect(enabled(tester, 'link-log-export'), isTrue);
  });

  testWidgets('the Size menu lists the five capacities and sets the one chosen', (tester) async {
    await pumpCard(tester);

    await tester.tap(find.byKey(const ValueKey('link-log-size')));
    await tester.pumpAndSettle();
    for (final size in ['2 MB', '4 MB', '16 MB', '32 MB']) {
      expect(find.text(size), findsWidgets);
    }
    await tester.tap(find.text('2 MB').last);
    await tester.pumpAndSettle();

    expect(capture.capacity, 2 * 1024 * 1024);
    expect(usage(tester), '0 KB of 2 MB used, 0 lines');
  });

  testWidgets('the buttons are at the left of their row and the size is at the right', (tester) async {
    await pumpCard(tester);

    final export = tester.getRect(find.byKey(const ValueKey('link-log-export')));
    final size = tester.getRect(find.byKey(const ValueKey('link-log-size')));
    final usageLeft = tester.getTopLeft(find.byKey(const ValueKey('link-log-usage'))).dx;
    final switchRight = tester.getTopRight(find.byKey(const ValueKey('link-log-enabled'))).dx;

    expect(export.left, closeTo(usageLeft, 1));
    expect(size.right, closeTo(switchRight, 1));
    expect(size.center.dy, closeTo(export.center.dy, 1));
  });

  testWidgets('the card fits a phone 320 points wide', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pumpCard(tester);
    await log(tester, 3);

    expect(tester.takeException(), isNull);
  });
}
