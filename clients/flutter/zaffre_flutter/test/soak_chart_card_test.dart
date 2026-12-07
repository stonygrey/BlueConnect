// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:zaffre_flutter/domain/soak_chart.dart';
import 'package:zaffre_flutter/domain/toasts.dart';
import 'package:zaffre_flutter/ui/soak_chart_card.dart';
import 'package:zaffre_flutter/ui/soak_chart_painter.dart';

import 'soak_chart_test.dart' show run, start;

/// [SoakChartCard] and the layout in [SoakChartGeometry], on runs built by
/// [run]. A Share item is not tapped, because the share sheet is a platform
/// plugin. [soakChartPng] is called directly.
void main() {
  Future<void> pumpCard(WidgetTester tester, List<SoakSample> samples) => tester.pumpWidget(MultiProvider(
        providers: [Provider<Toasts>.value(value: Toasts())],
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [SoakChartCard(samples: samples, started: samples.isEmpty ? null : start, deviceName: '${ProductConstants.deviceName} 7030')],
            ),
          ),
        ),
      ));

  String caption(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('soak-caption'))).data!;

  SoakChartPainter painter(WidgetTester tester) => tester.widget<CustomPaint>(find.byKey(const ValueKey('soak-chart'))).painter! as SoakChartPainter;

  /// Taps the middle of [column] of [columns] in the plot of the graph.
  Future<void> tapColumn(WidgetTester tester, int column, int columns) async {
    final chart = tester.getRect(find.byKey(const ValueKey('soak-chart')));
    final geometry = SoakChartGeometry(chart.width);
    await tester.tapAt(chart.topLeft + Offset(geometry.x(column, columns), SoakChartGeometry.plotTop + 70));
    await tester.pump();
  }

  group('geometry', () {
    // A graph 344 wide has a plot 272 wide from 52, and 140 high from 16.
    const geometry = SoakChartGeometry(344);

    test('the plot is the width less the gutter and the right margin, with a point every 2 pixels at most', () {
      expect(geometry.plotWidth, 272);
      expect(geometry.columnLimit, 136);
      expect(SoakChartGeometry.heightOf(SoakView.overTheRun), 226);
      expect(SoakChartGeometry.heightOf(SoakView.distribution), 178);
      expect(const SoakChartGeometry(672).columnLimit, 300);
      expect(const SoakChartGeometry(60).columnLimit, 1);
    });

    test('a column is drawn at its middle, and a connect time in proportion to the top of the axis', () {
      expect([for (var column = 0; column < 4; column++) geometry.x(column, 4)], [86, 154, 222, 290]);
      expect(geometry.y(500, 2000), 121);
      expect(geometry.y(1000, 2000), 86);
      expect(geometry.y(2000, 2000), 16);
      expect(geometry.y(0, 2000), 156);
    });

    test('a tap in the plot is in the column under it, and a tap outside the plot is in none', () {
      expect(geometry.columnAt(const Offset(52, 16), 4), 0);
      expect(geometry.columnAt(const Offset(119.9, 100), 4), 0);
      expect(geometry.columnAt(const Offset(120, 100), 4), 1);
      expect(geometry.columnAt(const Offset(323.9, 156), 4), 3);
      expect(geometry.columnAt(const Offset(51, 100), 4), isNull);
      expect(geometry.columnAt(const Offset(324, 100), 4), isNull);
      expect(geometry.columnAt(const Offset(100, 15), 4), isNull);
      expect(geometry.columnAt(const Offset(100, 170), 4), isNull);
      expect(geometry.columnAt(const Offset(100, 100), 0), isNull);
    });

    test('the box is at the bottom of the plot when the selected point is under it at the top', () {
      // The axis of a run of 100 and 800 ms reaches 800 ms. The box is 38
      // high, 2 inside the plot's edge.
      expect(SoakChartGeometry.calloutTop(geometry.y(100, 800)), 18);
      expect(SoakChartGeometry.calloutTop(geometry.y(800, 800)), 116);
      expect(SoakChartGeometry.calloutTop(63.9), 116);
      expect(SoakChartGeometry.calloutTop(64), 18);
      expect(SoakChartGeometry.calloutTop(null), 18);
    });

    test('the count is centred on its bar, and at the edge of the plot where it is wider than the room there', () {
      // The plot is from 52 to 324.
      expect(geometry.countMiddle(120, 22), 120);
      expect(geometry.countMiddle(64, 32), 68);
      expect(geometry.countMiddle(312, 32), 308);
    });

    test('the box is beside the column on the side with more room, and inside the plot', () {
      expect(geometry.calloutLeft(86, 120), 94);
      expect(geometry.calloutLeft(290, 120), 162);
      // Right of the column the box would end at 316 + 120, so it is moved
      // left to end at the plot's right edge, 324.
      expect(geometry.calloutLeft(188, 168), 156);
      expect(geometry.calloutLeft(188, 400), 52);
    });
  });

  group('card', () {
    testWidgets('with no sample the card shows a line of text and the Share menu is disabled', (tester) async {
      await pumpCard(tester, const []);

      expect(find.text('Connect time'), findsOneWidget);
      expect(caption(tester), 'Milliseconds, for each cycle of the run');
      expect(find.text('No cycle has finished.'), findsOneWidget);
      expect(find.byKey(const ValueKey('soak-chart')), findsNothing);
      expect(tester.widget<PopupMenuButton<String>>(find.byKey(const ValueKey('soak-share'))).enabled, isFalse);
      expect(find.text('Duration'), findsOneWidget);
      expect(find.text('Distribution'), findsOneWidget);
    });

    testWidgets('with a sample the card shows the graph, and its accessible label is the summary of the run', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpCard(tester, run([500, 1000, null, 2000]));

      expect(find.text('No cycle has finished.'), findsNothing);
      expect(find.bySemanticsLabel('4 cycles, connect time 500 to 2,000 ms, 1 connection failure, 0 command failures'), findsOneWidget);
      expect(tester.getSize(find.byKey(const ValueKey('soak-chart'))).height, 226);
      expect(painter(tester).view, SoakView.overTheRun);
      expect(painter(tester).selected, isNull);
      handle.dispose();
    });

    testWidgets('the Share menu has an item for the data and an item for the image', (tester) async {
      await pumpCard(tester, run([500, 600]));

      await tester.tap(find.byKey(const ValueKey('soak-share')));
      await tester.pumpAndSettle();

      expect(find.text('Share data (CSV)'), findsOneWidget);
      expect(find.text('Share image (PNG)'), findsOneWidget);
    });

    testWidgets('a tap on a column selects it, and a tap on the selected column clears the selection', (tester) async {
      await pumpCard(tester, run([500, 1000, null, 2000]));

      await tapColumn(tester, 1, 4);
      expect(painter(tester).selected, 1);

      await tapColumn(tester, 3, 4);
      expect(painter(tester).selected, 3);

      await tapColumn(tester, 3, 4);
      expect(painter(tester).selected, isNull);
    });

    testWidgets('a tap under the plot selects nothing', (tester) async {
      await pumpCard(tester, run([500, 1000]));

      final chart = tester.getRect(find.byKey(const ValueKey('soak-chart')));
      await tester.tapAt(chart.topLeft + const Offset(100, SoakChartGeometry.stripTop + 10));
      await tester.pump();

      expect(painter(tester).selected, isNull);
    });

    testWidgets('the samples of a new run clear the selection, and a sample added to the same run does not', (tester) async {
      final samples = run([500, 1000, 700]);
      await pumpCard(tester, samples);
      await tapColumn(tester, 1, 3);

      samples.add(SoakSample(4, start.add(const Duration(seconds: 12)), const Duration(milliseconds: 800), SoakResult.passed));
      await pumpCard(tester, samples);
      expect(painter(tester).selected, 1);

      await pumpCard(tester, run([600]));
      expect(painter(tester).selected, isNull);
    });

    testWidgets('a painter made after a sample was added to the list repaints', (tester) async {
      final samples = run([500, 1000]);
      await pumpCard(tester, samples);
      final before = painter(tester);

      await pumpCard(tester, samples);
      expect(painter(tester).shouldRepaint(before), isFalse);

      samples.add(SoakSample(3, start, null, SoakResult.connectionFailed));
      await pumpCard(tester, samples);
      expect(painter(tester).shouldRepaint(before), isTrue);
    });

    testWidgets('Distribution shows the histogram, its caption, and the cycles it leaves out', (tester) async {
      await pumpCard(tester, run([601, 650, 700, null]));

      await tester.tap(find.byKey(const ValueKey('soak-view-distribution')));
      await tester.pump();

      expect(painter(tester).view, SoakView.distribution);
      expect(caption(tester), 'Number of cycles in each 10 ms band');
      expect(tester.widget<Text>(find.byKey(const ValueKey('soak-note'))).data, '3 of 4 cycles. A cycle that failed before it connected has no connect time.');

      // A tap in the plot of the histogram selects nothing.
      await tapColumn(tester, 1, 4);
      await tester.tap(find.byKey(const ValueKey('soak-view-run')));
      await tester.pump();
      expect(painter(tester).selected, isNull);
      expect(find.byKey(const ValueKey('soak-note')), findsNothing);
    });

    testWidgets('a run of more cycles than the graph has columns says so in its caption', (tester) async {
      tester.view.physicalSize = const Size(408, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // The card is 408 wide less 16 at each side for the page, 4 for the
      // card's margin, and 16 for its padding, so the graph is 336 wide and
      // has 132 columns.
      await pumpCard(tester, run([for (var index = 0; index < 300; index++) 600.0 + index]));

      expect(tester.getSize(find.byKey(const ValueKey('soak-chart'))).width, 336);
      expect(caption(tester), 'Milliseconds, each point the slowest of up to 3 cycles');
    });

    testWidgets('the card fits a phone 320 points wide in both views, with a column selected', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await pumpCard(tester, run([500, null, 812, 3561], commandFailed: {3}));
      for (var column = 0; column < 4; column++) {
        await tapColumn(tester, column, 4);
      }
      await tester.tap(find.byKey(const ValueKey('soak-view-distribution')));
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });

  group('image', () {
    /// The width and height in the IHDR chunk of a PNG file.
    (int, int) pngSize(Uint8List png) {
      final data = ByteData.sublistView(png);
      return (data.getUint32(16), data.getUint32(20));
    }

    testWidgets('the shared image is a PNG file 712 logical pixels wide, at 2 pixels each', (tester) async {
      final samples = run([500, 640, 812]);

      final overTheRun = await tester.runAsync(() => soakChartPng(device: '${ProductConstants.deviceName} <7030>', started: start, samples: samples, view: SoakView.overTheRun));
      final distribution = await tester.runAsync(() => soakChartPng(device: '${ProductConstants.deviceName} <7030>', started: start, samples: samples, view: SoakView.distribution));

      // A header of 92, the graph, and a margin of 20. The histogram has no
      // strip and no legend, so its image is 48 lower.
      expect(overTheRun!.sublist(0, 8), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      expect(pngSize(overTheRun), (1424, 2 * (92 + 226 + 20)));
      expect(pngSize(distribution!), (1424, 2 * (92 + 178 + 20)));
    });

    testWidgets('the image is higher when its fourth line is wrapped', (tester) async {
      // The test font is 12 pixels wide for each character, so the caption
      // with the note after it is wider than the image.
      final samples = run([500, null, 812]);

      final distribution = await tester.runAsync(() => soakChartPng(device: '${ProductConstants.deviceName} 7030', started: start, samples: samples, view: SoakView.distribution));

      expect(pngSize(distribution!).$2, greaterThan(2 * (92 + 178 + 20)));
    });
  });

  group('palette', () {
    test('the palette of each theme takes its colours from the colour scheme', () {
      final light = ThemeData(colorSchemeSeed: const Color(0xFF0014A8), useMaterial3: true);
      final dark = ThemeData(colorSchemeSeed: const Color(0xFF0014A8), brightness: Brightness.dark, useMaterial3: true);

      expect(SoakPalette.of(light).line, light.colorScheme.primary);
      expect(SoakPalette.of(dark).connectionFailed, dark.colorScheme.error);
      expect(SoakPalette.of(light), SoakPalette.of(light));
      expect(SoakPalette.of(light), isNot(SoakPalette.of(dark)));
      expect(SoakPalette.file.surface, const Color(0xFFFFFFFF));
    });
  });
}
