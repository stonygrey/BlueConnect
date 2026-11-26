// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:zaffre_flutter/main.dart' as app;

/// Drives the app against a Verdigris board over the radio: select the board,
/// pair both tiers, run the High and Low commands, run three loop cycles, and
/// unpair. The serial number write changes the board's address, so the later
/// steps pass only if the scanner kept the board under one id.
///
/// It needs the board advertising, the Bluetooth permissions granted, and
/// `lib/device confirm` running in a loop to stand in for the button (see
/// `documents/clients.md`).
///
/// The spinner on the scan page never settles, so the helpers pump at a fixed
/// rate and do not use `pumpAndSettle`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pair, commands, loop, and unpair', (tester) async {
    await tester.pumpWidget(app.buildApp());

    // Other boards may be in range, so the board under test is the row marked
    // as paired with this app, or else the row that advertises a serial number.
    // The pairings load after the first frame, so the paired mark is given a
    // few seconds to appear.
    await waitFor(tester, find.byKey(const ValueKey('tab-devices')), const Duration(seconds: 60));
    await tester.tap(find.byKey(const ValueKey('tab-devices')));
    await pump(tester);
    final pairedRow = find.byWidgetPredicate((w) => w is Icon && (w.semanticLabel ?? '').startsWith('paired: '));
    for (var i = 0; i < 40 && pairedRow.evaluate().isEmpty; i++) {
      await pump(tester);
    }
    if (pairedRow.evaluate().isNotEmpty) {
      await tester.tap(pairedRow.first);
      await pump(tester);
      // Selecting a row opens the Noise tab. The tiers the app holds from
      // earlier use are unpaired. The board then advertises its serial
      // number from a new address, and the scanner lists it under the
      // platform's id.
      for (final tier in ['high', 'low']) {
        if (find.byKey(ValueKey('unpair-$tier')).evaluate().isNotEmpty) {
          await waitEnabled(tester, 'unpair-$tier');
          await tapKey(tester, 'unpair-$tier');
          await waitForText(tester, 'status-$tier', 'Not paired', const Duration(seconds: 45));
        }
      }
      await tester.tap(find.byKey(const ValueKey('tab-devices')));
      await pump(tester);
    }
    final namedRow = find.textContaining(RegExp(r'^Verdigris [0-9]+$'));
    await waitFor(tester, namedRow, const Duration(seconds: 60));
    await tester.tap(namedRow.first);
    await pump(tester);

    // Pair High, then Low; the confirm comes over USB from the watcher.
    for (final tier in ['high', 'low']) {
      await waitEnabled(tester, 'pair-$tier');
      await tapKey(tester, 'pair-$tier');
      await waitForText(tester, 'status-$tier', 'Sessions are encrypted', const Duration(seconds: 45));
    }

    // High: serial read and write, echo.
    await tester.tap(find.byKey(const ValueKey('tab-high')));
    await pump(tester);
    await tapAndExpectToast(tester, 'serial-read-high', 'Advertising as');
    await tapAndExpectToast(tester, 'serial-write-high', 'Now advertising as');
    // The LED card is switched off in the app, so the LED read and toggle
    // steps are switched off here.
    // await waitEnabled(tester, 'led-high');
    // await tapKey(tester, 'led-high');
    // await waitForText(tester, 'led-label-high', 'Tap to switch', const Duration(seconds: 45));
    // final before = textOf(tester, 'led-label-high');
    // await waitEnabled(tester, 'led-high');
    // await tapKey(tester, 'led-high');
    // await waitUntil(tester, () => textOf(tester, 'led-label-high') != before && textOf(tester, 'led-label-high').contains('Tap to switch'), const Duration(seconds: 45));
    await tapAndExpectToast(tester, 'echo-write-high', 'Hello, Verdigris!');

    // Low: echo works, and the device refuses to read the serial number.
    await tester.tap(find.byKey(const ValueKey('tab-low')));
    await pump(tester);
    await tapAndExpectToast(tester, 'echo-write-low', 'Hello, Verdigris!');
    await tapAndExpectToast(tester, 'serial-read-low', 'STATUS_PERMISSION_DENIED');

    // Loop: three cycles with no failures.
    await tester.tap(find.byKey(const ValueKey('tab-tools')));
    await pump(tester);
    await waitEnabled(tester, 'loop-start');
    await tapKey(tester, 'loop-start');
    await waitUntil(tester, () => (int.tryParse(textOf(tester, 'loop-tests')) ?? 0) >= 3, const Duration(seconds: 180));
    await tapKey(tester, 'loop-stop');
    await waitEnabled(tester, 'loop-start', const Duration(seconds: 60));
    expect(textOf(tester, 'loop-connection-failures'), '0');
    expect(textOf(tester, 'loop-command-failures'), '0');

    // Unpair both tiers.
    await tester.tap(find.byKey(const ValueKey('tab-noise')));
    await pump(tester);
    for (final tier in ['high', 'low']) {
      await waitEnabled(tester, 'unpair-$tier');
      await tapKey(tester, 'unpair-$tier');
      await waitForText(tester, 'status-$tier', 'Not paired', const Duration(seconds: 45));
    }
  });
}

Future<void> pump(WidgetTester tester) => tester.pump(const Duration(milliseconds: 300));

/// Taps the widget with [key] after scrolling it into view: a tap on a
/// widget below the fold of a scrolling page is dropped.
Future<void> tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await pump(tester);
  await tester.tap(finder);
}

Future<void> waitUntil(WidgetTester tester, bool Function() condition, Duration timeout) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await pump(tester);
    if (condition()) return;
  }
  fail('condition not met within $timeout');
}

Future<void> waitFor(WidgetTester tester, Finder finder, Duration timeout) => waitUntil(tester, () => finder.evaluate().isNotEmpty, timeout);

bool isEnabled(WidgetTester tester, String key) {
  final finder = find.byKey(ValueKey(key));
  if (finder.evaluate().isEmpty) return false;
  final widget = tester.widget(finder);
  return switch (widget) {
    ButtonStyleButton b => b.onPressed != null,
    IconButton b => b.onPressed != null,
    InkWell w => w.onTap != null,
    _ => true,
  };
}

Future<void> waitEnabled(WidgetTester tester, String key, [Duration timeout = const Duration(seconds: 60)]) =>
    waitUntil(tester, () => isEnabled(tester, key), timeout);

String textOf(WidgetTester tester, String key) {
  final finder = find.byKey(ValueKey(key));
  if (finder.evaluate().isEmpty) return '';
  return (tester.widget(finder) as Text).data ?? '';
}

Future<void> waitForText(WidgetTester tester, String key, String text, Duration timeout) =>
    waitUntil(tester, () => textOf(tester, key).contains(text), timeout);

Future<void> tapAndExpectToast(WidgetTester tester, String key, String text) async {
  await waitEnabled(tester, key);
  await tapKey(tester, key);
  await waitUntil(tester, () => find.textContaining(text).evaluate().isNotEmpty, const Duration(seconds: 45));
}
