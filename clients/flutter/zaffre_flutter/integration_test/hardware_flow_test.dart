// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:zaffre_flutter/main.dart' as app;

/// Drives the app against a board over the radio: select the board,
/// register both tiers, run the High and Low commands, list the board's images
/// through MCUmgr, run three loop cycles, unregister, and check on the device list
/// that the board advertises no pinned slot. The advertising interval write changes the board's address, so the later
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

  testWidgets('register, commands, MCUmgr, loop, and unregister', (tester) async {
    await tester.pumpWidget(app.buildApp());

    // Other boards may be in range, so the board under test is the row marked
    // as registered with this app, or else the row that advertises a serial number.
    // The registrations load after the first frame, so the registered mark is given a
    // few seconds to appear. The app opens the page of a device it restored
    // at start, so the test goes back to the list each time it looks.
    final registeredRow = find.byWidgetPredicate((w) => w is Icon && (w.semanticLabel ?? '').startsWith('registered: '));
    for (var i = 0; i < 40 && registeredRow.evaluate().isEmpty; i++) {
      await openDevices(tester);
    }
    if (registeredRow.evaluate().isNotEmpty) {
      await tester.tap(registeredRow.first);
      await pump(tester);
      await openSection(tester, 'security');
      // The tiers the app holds from earlier use are unregistered. The board then advertises its serial
      // number from a new address, and the scanner lists it under the
      // platform's id.
      for (final tier in ['high', 'low']) {
        if (find.byKey(ValueKey('unregister-$tier')).evaluate().isNotEmpty) {
          await waitEnabled(tester, 'unregister-$tier');
          await tapKey(tester, 'unregister-$tier');
          await waitForText(tester, 'status-$tier', 'Not registered', const Duration(seconds: 45));
        }
      }
      await openDevices(tester);
    }
    final namedRow = find.textContaining(RegExp('^${RegExp.escape(ProductConstants.deviceName)}: ([^:]+: )?[0-9]+\$'));
    await waitFor(tester, namedRow, const Duration(seconds: 60));
    await tester.tap(namedRow.first);
    await pump(tester);
    await openSection(tester, 'security');

    // Register High, then Low; the confirm comes over USB from the watcher.
    for (final tier in ['high', 'low']) {
      await waitEnabled(tester, 'register-$tier');
      await tapKey(tester, 'register-$tier');
      await waitForText(tester, 'status-$tier', 'Sessions are encrypted', const Duration(seconds: 45));
    }

    // High: the temperature, and the advertising interval read and written.
    // Write sends the interval that Read returned, so the board keeps its
    // interval.
    await openSection(tester, 'commands');
    await tapAndExpectToast(tester, 'temperature-read-high', 'Temperature');
    await tapAndExpectToast(tester, 'interval-read-high', 'Advertising interval');
    await tapAndExpectToast(tester, 'interval-write-high', 'Advertising interval is now');

    // Low: the temperature is read, and the device refuses to read the
    // advertising interval.
    await tester.tap(find.byKey(const ValueKey('tier-low')));
    await pump(tester);
    await tapAndExpectToast(tester, 'temperature-read-low', 'Temperature');
    await tapAndExpectToast(tester, 'interval-read-low', 'STATUS_PERMISSION_DENIED');

    // MCUmgr: the image list comes back as a table.
    await openSection(tester, 'mcumgr');
    // The page is a lazy list, which builds the image group's rows only
    // when they are near the visible part, so the test scrolls to the row.
    await tester.scrollUntilVisible(find.byKey(const ValueKey('command-image-list')), 200, scrollable: find.byType(Scrollable).first);
    await tapKey(tester, 'command-image-list');
    await waitEnabled(tester, 'run');
    await tapKey(tester, 'run');
    await waitFor(tester, find.byKey(const ValueKey('table')), const Duration(seconds: 45));
    expect(find.textContaining('running'), findsWidgets);

    // Connect on the device's page opens a high privilege session, because
    // the app is registered in both tiers. The device accepts one connection, so
    // a High command and an MCUmgr command pass only if they run on that
    // session. A Low command is refused by the app.
    await openDevicePage(tester);
    await waitEnabled(tester, 'connect');
    await tapKey(tester, 'connect');
    await waitForText(tester, 'connection', 'Connected, high privilege', const Duration(seconds: 45));
    await openSection(tester, 'commands');
    await tester.tap(find.byKey(const ValueKey('tier-high')));
    await pump(tester);
    await tapAndExpectToast(tester, 'temperature-read-high', 'Temperature');
    await tester.tap(find.byKey(const ValueKey('tier-low')));
    await pump(tester);
    await tapAndExpectToast(tester, 'temperature-read-low', 'The open session is high privilege');
    await openSection(tester, 'mcumgr');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('command-image-list')), 200, scrollable: find.byType(Scrollable).first);
    await tapKey(tester, 'command-image-list');
    await waitEnabled(tester, 'run');
    await tapKey(tester, 'run');
    await waitFor(tester, find.byKey(const ValueKey('table')), const Duration(seconds: 45));
    await openDevicePage(tester);
    expect(textOf(tester, 'connection'), contains('Connected, high privilege'));

    // After Disconnect a command connects for itself again.
    await waitEnabled(tester, 'disconnect');
    await tapKey(tester, 'disconnect');
    await waitForText(tester, 'connection', 'Not connected', const Duration(seconds: 45));
    await openSection(tester, 'commands');
    await tester.tap(find.byKey(const ValueKey('tier-low')));
    await pump(tester);
    await tapAndExpectToast(tester, 'temperature-read-low', 'Temperature');

    // Loop: three cycles with no failures.
    await openSection(tester, 'soak');
    await waitEnabled(tester, 'loop-start');
    await tapKey(tester, 'loop-start');
    await waitUntil(tester, () => (int.tryParse(textOf(tester, 'loop-tests')) ?? 0) >= 3, const Duration(seconds: 180));
    await tapKey(tester, 'loop-stop');
    await waitEnabled(tester, 'loop-start', const Duration(seconds: 60));
    expect(textOf(tester, 'loop-connection-failures'), '0');
    expect(textOf(tester, 'loop-command-failures'), '0');

    // Unregister both tiers. The app shows the warning "Unregistered. Device not
    // reached." when the device-side Unregister fails, so each unregister passes only
    // without that toast.
    await openSection(tester, 'security');
    final notReached = find.descendant(of: find.byKey(const ValueKey('toast')), matching: find.textContaining('Device not reached'));
    for (final tier in ['high', 'low']) {
      await waitEnabled(tester, 'unregister-$tier');
      await tapKey(tester, 'unregister-$tier');
      var warned = false;
      await waitUntil(tester, () {
        warned = warned || notReached.evaluate().isNotEmpty;
        return textOf(tester, 'status-$tier').contains('Not registered');
      }, const Duration(seconds: 45));
      for (var i = 0; i < 3; i++) {
        await pump(tester);
        warned = warned || notReached.evaluate().isNotEmpty;
      }
      expect(warned, isFalse, reason: 'Unregister $tier did not reach the board: the app showed "Unregistered. Device not reached."');
    }

    // The app clears its own registration even when the device-side Unregister fails,
    // so the statuses do not show that the board cleared its slots. The
    // board advertises the slots that hold a pinned key, and the expanded
    // row on the device list shows them as Slots pinned. The board's row is
    // looked up on each pass, because the board may come back under another
    // id, and a row under a new id starts collapsed.
    await openDevices(tester);
    final boardRow = find.ancestor(
      of: namedRow,
      matching: find.byWidgetPredicate((w) => w is Card && w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('device-row-')),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    var pinned = '(row not found)';
    while (true) {
      await pump(tester);
      if (boardRow.evaluate().isNotEmpty) {
        final row = boardRow.first;
        final toggle = find.descendant(
          of: row,
          matching: find.byWidgetPredicate((w) => w is IconButton && w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('adv-toggle-')),
        );
        final state = find.descendant(of: toggle, matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Show advertisement'));
        final expanded = state.evaluate().isNotEmpty && (tester.widget<Semantics>(state.first).properties.expanded ?? false);
        if (!expanded && toggle.evaluate().isNotEmpty) {
          await tester.ensureVisible(toggle.first);
          await pump(tester);
          await tester.tap(toggle.first);
          await pump(tester);
          await pump(tester);
        }
        final field = find.descendant(of: row, matching: find.byKey(const ValueKey('field-Slots pinned')));
        pinned = field.evaluate().isEmpty ? '(no Slots pinned row)' : (tester.widget<Text>(field.first).data ?? '');
        if (pinned == 'None') break;
      }
      if (DateTime.now().isAfter(deadline)) fail('The board still advertises Slots pinned: $pinned after unregistering both tiers.');
    }
  });
}

Future<void> pump(WidgetTester tester) => tester.pump(const Duration(milliseconds: 300));

/// Goes back until the device list is the open page.
Future<void> openDevices(WidgetTester tester) async {
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await tester.tap(find.byType(BackButton));
    await pump(tester);
    await pump(tester);
  }
  await pump(tester);
}

/// Goes back until the selected device's page, which has the Connect button
/// and the connection line, is the open page.
Future<void> openDevicePage(WidgetTester tester) async {
  final line = find.byKey(const ValueKey('connection'));
  for (var i = 0; i < 4 && line.evaluate().isEmpty; i++) {
    await tester.tap(find.byType(BackButton));
    await pump(tester);
    await pump(tester);
  }
  expect(line, findsOneWidget);
}

/// Opens a section of the selected device's page. The test goes back until
/// the page with the section's row is the open page.
Future<void> openSection(WidgetTester tester, String name) async {
  final row = find.byKey(ValueKey('section-$name'));
  for (var i = 0; i < 4 && row.evaluate().isEmpty; i++) {
    await tester.tap(find.byType(BackButton));
    await pump(tester);
    await pump(tester);
  }
  await tapKey(tester, 'section-$name');
  await pump(tester);
  await pump(tester);
}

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

/// The text is looked for in the snackbar only, because the titles of the
/// cards on the Commands page hold the same words.
Future<void> tapAndExpectToast(WidgetTester tester, String key, String text) async {
  await waitEnabled(tester, key);
  await tapKey(tester, key);
  final toast = find.descendant(of: find.byKey(const ValueKey('toast')), matching: find.textContaining(text));
  await waitUntil(tester, () => toast.evaluate().isNotEmpty, const Duration(seconds: 45));
}
