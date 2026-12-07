// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../domain/soak_chart.dart';
import '../domain/soak_csv.dart';

/// The colours of a soak graph.
final class SoakPalette {
  const SoakPalette({
    required this.surface,
    required this.ink,
    required this.secondaryInk,
    required this.grid,
    required this.axis,
    required this.strip,
    required this.line,
    required this.connectionFailed,
    required this.commandFailed,
  });

  /// The colours of the graph on the Soak test page, from the theme's colour
  /// scheme, so the graph has the colours of the light or the dark theme,
  /// whichever the page has. [surface] is
  /// the colour of the card the graph is drawn on. Material's colour scheme
  /// has no warning colour, so [commandFailed] is an amber chosen for each
  /// brightness.
  factory SoakPalette.of(ThemeData theme) {
    final scheme = theme.colorScheme;
    return SoakPalette(
      surface: theme.cardTheme.color ?? scheme.surfaceContainerLow,
      ink: scheme.onSurface,
      secondaryInk: scheme.onSurfaceVariant,
      grid: scheme.outlineVariant,
      axis: scheme.outline,
      strip: scheme.surfaceContainerHighest,
      line: scheme.primary,
      connectionFailed: scheme.error,
      commandFailed: theme.brightness == Brightness.dark ? const Color(0xFFFFB300) : const Color(0xFFE65100),
    );
  }

  /// Fixed colours on white for the shared image, which is opened outside the
  /// app and has no theme. The line is the seed colour of the app's theme.
  static const file = SoakPalette(
    surface: Color(0xFFFFFFFF),
    ink: Color(0xFF212121),
    secondaryInk: Color(0xFF616161),
    grid: Color(0xFFE0E0E0),
    axis: Color(0xFF9E9E9E),
    strip: Color(0xFFF5F5F5),
    line: Color(0xFF0014A8),
    connectionFailed: Color(0xFFC62828),
    commandFailed: Color(0xFFE65100),
  );

  final Color surface;
  final Color ink;
  final Color secondaryInk;
  final Color grid;
  final Color axis;
  final Color strip;
  final Color line;
  final Color connectionFailed;
  final Color commandFailed;

  @override
  bool operator ==(Object other) =>
      other is SoakPalette &&
      other.surface == surface &&
      other.ink == ink &&
      other.secondaryInk == secondaryInk &&
      other.grid == grid &&
      other.axis == axis &&
      other.strip == strip &&
      other.line == line &&
      other.connectionFailed == connectionFailed &&
      other.commandFailed == commandFailed;

  @override
  int get hashCode => Object.hash(surface, ink, secondaryInk, grid, axis, strip, line, connectionFailed, commandFailed);
}

/// The layout of a soak graph [width] wide, in logical pixels from its top
/// left corner. The labels of the vertical axis end at [gutter], and the plot
/// starts at [left]. [right] is half the width of "100,000", which the
/// histogram prints centred on the plot's right edge. The distances other
/// than the plot's width are the same at every width, so the 11-pixel labels
/// fit them.
final class SoakChartGeometry {
  const SoakChartGeometry(this.width);

  static const gutter = 44.0;
  static const left = 52.0;
  static const right = 20.0;
  static const plotTop = 16.0;
  static const plotHeight = 140.0;
  static const stripTop = plotTop + plotHeight + 5;
  static const stripHeight = 20.0;
  static const labelBase = stripTop + stripHeight + 15;
  static const legendMiddle = labelBase + 18;

  /// The baseline of the labels under the histogram. That view has no strip
  /// of failures, so its labels are directly under the plot.
  static const bandLabelBase = plotTop + plotHeight + 15;

  /// The height of the graph of [view]. The histogram has no strip and no
  /// legend, so it ends under the labels of its bands.
  static double heightOf(SoakView view) => switch (view) {
        SoakView.overTheRun => legendMiddle + 12,
        SoakView.distribution => bandLabelBase + 7,
      };

  /// The least height between the histogram's tallest bar and the top
  /// gridline. The count of that bar is printed there: an 11-pixel label on
  /// a rectangle 14 high that starts 1 above the bar.
  static const countRoom = 18.0;

  /// The size of the box beside a selected column, apart from its width,
  /// which is that of its longer line and [calloutPadding] at each side.
  static const calloutHeight = 38.0;
  static const calloutPadding = 8.0;

  final double width;

  double get plotWidth => width - left - right;

  /// How many points the graph of connect time against the cycle number has
  /// at most. Its line is 2 pixels wide, so its points are 2 pixels apart or
  /// more.
  int get columnLimit => max(1, plotWidth ~/ 2);

  /// The middle of [column] of [columns].
  double x(int column, int columns) => left + (column + 0.5) * plotWidth / columns;

  /// Where a connect time is drawn on an axis that reaches [top]
  /// milliseconds.
  double y(double milliseconds, int top) => plotTop + plotHeight - milliseconds / top * plotHeight;

  /// The column of [columns] under a tap at [position], or null for a tap
  /// outside the plot.
  int? columnAt(Offset position, int columns) {
    if (columns == 0 || position.dx < left || position.dx >= left + plotWidth) return null;
    if (position.dy < plotTop || position.dy > plotTop + plotHeight) return null;
    return min(columns - 1, (position.dx - left) * columns ~/ plotWidth);
  }

  /// The left edge of the box [boxWidth] wide beside the column at [x]. The
  /// box is on the side of the column that has more room, and inside the
  /// plot.
  double calloutLeft(double x, double boxWidth) {
    final beside = x > left + plotWidth / 2 ? x - 8 - boxWidth : x + 8;
    return beside.clamp(left, max(left, left + plotWidth - boxWidth)).toDouble();
  }

  /// The middle of the count above the histogram's tallest bar. The count is
  /// [countWidth] wide with its background, and it is centred on [x], the
  /// middle of the bar. Where that would put part of it outside the plot, it
  /// is at the plot's edge.
  double countMiddle(double x, double countWidth) => max(left + countWidth / 2, min(x, left + plotWidth - countWidth / 2));

  /// The top edge of the box beside a column whose point is at [pointY]. The
  /// box is at the top of the plot. It is at the bottom when the point is in
  /// the part of the plot that the box covers at the top, so that the box
  /// does not cover the point. [pointY] is null for a column with no connect
  /// time.
  static double calloutTop(double? pointY) =>
      pointY != null && pointY < plotTop + 2 + calloutHeight + 8 ? plotTop + plotHeight - calloutHeight - 2 : plotTop + 2;
}

/// Draws the graph of [view] on [canvas], [width] wide and
/// [SoakChartGeometry.heightOf] high, from the canvas origin. [selected] is the
/// column the user tapped, and the graph of connect time against the cycle
/// number marks it and prints its cycle, time, and outcome beside it. The
/// Soak test page and the shared image are both drawn by this function.
///
/// The labels are 11 logical pixels at every text size setting of the phone,
/// because the layout's distances are fixed. They are in [fontFamily], or in
/// the platform's default font when it is null.
void paintSoakChart(Canvas canvas, double width, SoakPalette palette, List<SoakSample> samples, SoakView view, {int? selected, String? fontFamily}) {
  final drawing = _Drawing(canvas, palette, SoakChartGeometry(width), fontFamily);
  switch (view) {
    case SoakView.overTheRun:
      drawing.overTheRun(samples, selected);
    case SoakView.distribution:
      drawing.distribution(samples);
  }
}

/// The graph of the Soak test page.
class SoakChartPainter extends CustomPainter {
  SoakChartPainter({required this.samples, required this.view, required this.selected, required this.palette, this.fontFamily}) : _count = samples.length;

  final List<SoakSample> samples;
  final SoakView view;
  final int? selected;
  final SoakPalette palette;

  /// The font of the labels, which the card takes from the theme.
  final String? fontFamily;

  /// The length of [samples] when the painter was made. The soak loop adds to
  /// one list during a run, so the list of the next painter is the same
  /// object, and only its length shows that a cycle has finished.
  final int _count;

  @override
  void paint(Canvas canvas, Size size) => paintSoakChart(canvas, size.width, palette, samples, view, selected: selected, fontFamily: fontFamily);

  @override
  bool shouldRepaint(SoakChartPainter oldDelegate) =>
      !identical(oldDelegate.samples, samples) ||
      oldDelegate._count != _count ||
      oldDelegate.view != view ||
      oldDelegate.selected != selected ||
      oldDelegate.palette != palette ||
      oldDelegate.fontFamily != fontFamily;
}

/// The size of the shared image in logical pixels, and its scale. The plot is
/// 600 wide, so the graph of a long run has up to 300 points. The image has 2
/// pixels to the logical pixel, so its 11-pixel labels are legible when it is
/// enlarged.
const _imageMargin = 20.0;
const _imageHeader = 92.0;
const _imagePlotWidth = 600.0;
const _imageScale = 2.0;

/// A PNG image of the run for sharing: four lines above the graph of [view],
/// in the colours of [SoakPalette.file] on a white background. The lines are
/// a title, [device] and the start of the run, [SoakChart.summary], and the
/// graph's caption with the histogram's note after it. The fourth line is
/// wrapped when it is wider than the image, and the graph is then lower by
/// the height of the added lines. The image marks no selected column.
///
/// [device] is the name the Soak test page shows, and [fontFamily] is the
/// font of the page's text. The image is a PNG because
/// `Picture.toImage` and `Image.toByteData` produce one from the function
/// that draws the page's graph, with no other dependency.
Future<Uint8List> soakChartPng({
  required String device,
  required DateTime started,
  required List<SoakSample> samples,
  required SoakView view,
  String? fontFamily,
}) async {
  const palette = SoakPalette.file;
  const chartWidth = SoakChartGeometry.left + _imagePlotWidth + SoakChartGeometry.right;
  const width = _imageMargin + chartWidth + _imageMargin;
  final limit = const SoakChartGeometry(chartWidth).columnLimit;
  final histogram = SoakChart.histogram(samples);
  final caption = view == SoakView.overTheRun ? SoakChart.runCaption(samples.length, limit) : SoakChart.distributionCaption(histogram);
  final note = view == SoakView.overTheRun ? null : SoakChart.distributionNote(histogram, samples.length);

  final fourth = TextPainter(
    text: TextSpan(text: note == null ? caption : '$caption. $note', style: TextStyle(color: palette.secondaryInk, fontSize: 12, fontFamily: fontFamily)),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: width - 2 * _imageMargin);
  final header = _imageHeader + fourth.height - fourth.preferredLineHeight;
  final height = header + SoakChartGeometry.heightOf(view) + _imageMargin;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(_imageScale);
  canvas.drawRect(Rect.fromLTWH(0, 0, width, height), Paint()..color = palette.surface);
  _text(canvas, 'Soak test: connect time', _imageMargin, 30, _Anchor.start, palette.ink, fontFamily, size: 16, weight: FontWeight.w500);
  _text(canvas, '$device, started ${SoakCsv.dateAndTime(started)}', _imageMargin, 50, _Anchor.start, palette.secondaryInk, fontFamily, size: 12);
  _text(canvas, SoakChart.summary(samples), _imageMargin, 66, _Anchor.start, palette.secondaryInk, fontFamily, size: 12);
  fourth.paint(canvas, Offset(_imageMargin, 82 - fourth.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
  fourth.dispose();
  canvas.translate(_imageMargin, header);
  paintSoakChart(canvas, chartWidth, palette, samples, view, fontFamily: fontFamily);

  final picture = recorder.endRecording();
  final image = await picture.toImage((width * _imageScale).round(), (height * _imageScale).round());
  picture.dispose();
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

enum _Anchor { start, middle, end }

/// Prints one line with its baseline at [baseline], and returns its width.
/// [anchor] says which point of the line is at [x].
double _text(Canvas canvas, String text, double x, double baseline, _Anchor anchor, Color colour, String? family, {double size = 11, FontWeight weight = FontWeight.w400}) {
  final painter = _line(text, colour, family, size, weight);
  final width = painter.width;
  final left = switch (anchor) {
    _Anchor.start => x,
    _Anchor.middle => x - width / 2,
    _Anchor.end => x - width,
  };
  painter.paint(canvas, Offset(left, baseline - painter.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
  painter.dispose();
  return width;
}

TextPainter _line(String text, Color colour, String? family, double size, FontWeight weight) => TextPainter(
      text: TextSpan(text: text, style: TextStyle(color: colour, fontSize: size, fontWeight: weight, fontFamily: family)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

/// Draws one graph on [canvas], in the colours of [palette], at the positions
/// of [geometry].
final class _Drawing {
  _Drawing(this.canvas, this.palette, this.geometry, this.fontFamily);

  static const _left = SoakChartGeometry.left;
  static const _gutter = SoakChartGeometry.gutter;
  static const _plotTop = SoakChartGeometry.plotTop;
  static const _plotHeight = SoakChartGeometry.plotHeight;
  static const _stripTop = SoakChartGeometry.stripTop;
  static const _stripHeight = SoakChartGeometry.stripHeight;
  static const _labelBase = SoakChartGeometry.labelBase;
  static const _legendMiddle = SoakChartGeometry.legendMiddle;

  final Canvas canvas;
  final SoakPalette palette;
  final SoakChartGeometry geometry;
  final String? fontFamily;

  double get _plotWidth => geometry.plotWidth;

  void overTheRun(List<SoakSample> samples, int? selected) {
    final limit = geometry.columnLimit;
    final columns = SoakChart.columns(samples, limit);
    final longest = columns.fold(0.0, (longest, column) => max(longest, column.connectMs ?? 0));
    final axis = SoakChart.axis(longest, 10);
    final top = axis.step * axis.divisions;
    _verticalAxis(axis.step, axis.divisions);

    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(_left, _stripTop, _plotWidth, _stripHeight), const Radius.circular(4)),
      Paint()..color = palette.strip,
    );
    _text(canvas, 'Failed', _gutter, _stripTop + 14, _Anchor.end, palette.secondaryInk, fontFamily);
    _text(canvas, 'Cycle', _gutter, _labelBase, _Anchor.end, palette.secondaryInk, fontFamily);
    for (final cycle in SoakChart.cycleLabels(samples.length, limit, _plotWidth)) {
      final x = geometry.x(SoakChart.columnOf(cycle - 1, samples.length, limit), columns.length);
      _text(canvas, SoakChart.grouped(cycle), x, _labelBase, _Anchor.middle, palette.secondaryInk, fontFamily);
    }

    double x(int column) => geometry.x(column, columns.length);
    double y(double milliseconds) => geometry.y(milliseconds, top);

    final marked = selected != null && selected >= 0 && selected < columns.length ? selected : null;
    if (marked != null) {
      _lineBetween(x(marked), _plotTop, x(marked), _plotTop + _plotHeight, palette.secondaryInk);
    }

    final line = Paint()
      ..color = palette.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final path = Path();
    for (final run in SoakChart.runs(columns)) {
      if (run.to - run.from == 1) {
        // A column with no neighbour that has a connect time is a dot 4
        // pixels across. A dot as wide as the line is hard to see on a
        // phone, and the first cycle of every run is such a column.
        canvas.drawCircle(Offset(x(run.from), y(columns[run.from].connectMs!)), 2, Paint()..color = palette.line);
        continue;
      }
      path.moveTo(x(run.from), y(columns[run.from].connectMs!));
      for (var column = run.from + 1; column < run.to; column++) {
        path.lineTo(x(column), y(columns[column].connectMs!));
      }
    }
    canvas.drawPath(path, line);

    for (var column = 0; column < columns.length; column++) {
      // The markers of neighbouring columns overlap when the columns are
      // closer than a marker is wide, so each has an outline in the strip's
      // colour that separates it from the one under it.
      if (columns[column].connectionFailures > 0) {
        _connectionMarker(x(column), _stripTop + _stripHeight / 2, palette.strip);
      }
      if (columns[column].commandFailures > 0) {
        _commandMarker(x(column), _stripTop + _stripHeight / 2, palette.strip);
      }
    }

    if (marked != null) {
      final time = columns[marked].connectMs;
      final pointY = time == null ? null : y(time);
      if (pointY != null) {
        final point = Offset(x(marked), pointY);
        canvas.drawCircle(point, 5, Paint()..color = palette.line);
        canvas.drawCircle(
          point,
          5,
          Paint()
            ..color = palette.surface
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
      _callout(x(marked), pointY, columns[marked]);
    }

    _connectionMarker(_left + 7, _legendMiddle, palette.surface);
    final legend = _text(canvas, 'Connection failed', _left + 19, _legendMiddle + 4, _Anchor.start, palette.secondaryInk, fontFamily);
    // The second marker follows the first label at whatever width the font
    // gives that label.
    _commandMarker(_left + 19 + legend + 23, _legendMiddle, palette.surface);
    _text(canvas, 'Command failed', _left + 19 + legend + 35, _legendMiddle + 4, _Anchor.start, palette.secondaryInk, fontFamily);
  }

  void distribution(List<SoakSample> samples) {
    final histogram = SoakChart.histogram(samples);
    final bands = histogram.counts.length;
    final tallest = histogram.tallest;
    final axis = SoakChart.countAxis(tallest, _plotHeight, SoakChartGeometry.countRoom);
    _verticalAxis(axis.step, axis.divisions);

    const labelBase = SoakChartGeometry.bandLabelBase;
    if (bands == 0) {
      _text(canvas, 'ms', _gutter, labelBase, _Anchor.end, palette.secondaryInk, fontFamily);
      return;
    }

    final band = _plotWidth / bands;
    final bar = (band - 4).clamp(2.0, 24.0).toDouble();
    const bottom = _plotTop + _plotHeight;
    final fill = Paint()..color = palette.line;
    var labelled = false;
    for (var index = 0; index < bands; index++) {
      final count = histogram.counts[index];
      if (count == 0) continue;
      // A bar of one cycle on a tall axis would be under a pixel high, so a
      // bar is 2 or more.
      final height = max(2.0, count / (axis.step * axis.divisions) * _plotHeight);
      final left = _left + index * band + (band - bar) / 2;
      final top = bottom - height;
      final corner = Radius.circular(min(4, min(height, bar / 2)));
      canvas.drawRRect(RRect.fromLTRBAndCorners(left, top, left + bar, bottom, topLeft: corner, topRight: corner), fill);
      // The count is printed on the tallest bar only. The axis gives the
      // others.
      if (count == tallest && !labelled) {
        labelled = true;
        _barCount(SoakChart.grouped(count), left + bar / 2, top);
      }
    }

    final every = (bands + 3) ~/ 4;
    var first = 0.0;
    for (var edge = 0; edge <= bands; edge += every) {
      final value = histogram.lowerBound + edge * histogram.bandWidth;
      final width = _text(canvas, SoakChart.grouped(value), _left + edge * band, labelBase, _Anchor.middle, palette.secondaryInk, fontFamily);
      if (edge == 0) first = width;
    }
    // The first band's label is centred on the plot's left edge, so "ms"
    // ends 4 pixels left of it, or at the gutter when that is further left.
    _text(canvas, 'ms', min(_gutter, _left - first / 2 - 4), labelBase, _Anchor.end, palette.secondaryInk, fontFamily);
  }

  /// The count of the tallest bar, above that bar, whose middle is at [x] and
  /// whose top is at [barTop]. A gridline between the bar and the top of the
  /// plot can be at the height of the count. The rectangle in the surface
  /// colour behind the count covers that part of the line.
  void _barCount(String text, double x, double barTop) {
    final painter = _line(text, palette.ink, fontFamily, 11, FontWeight.w500);
    final width = painter.width + 4;
    painter.dispose();
    final middle = geometry.countMiddle(x, width);
    canvas.drawRect(Rect.fromLTWH(middle - width / 2, barTop - 15, width, 14), Paint()..color = palette.surface);
    _text(canvas, text, middle, barTop - 4, _Anchor.middle, palette.ink, fontFamily, weight: FontWeight.w500);
  }

  /// The baseline, [divisions] gridlines above it, and their values at the
  /// left.
  void _verticalAxis(int step, int divisions) {
    for (var tick = 0; tick <= divisions; tick++) {
      final y = _plotTop + _plotHeight - tick * _plotHeight / divisions;
      _lineBetween(_left, y, _left + _plotWidth, y, tick == 0 ? palette.axis : palette.grid);
      _text(canvas, SoakChart.grouped(tick * step), _gutter, y + 4, _Anchor.end, palette.secondaryInk, fontFamily);
    }
  }

  /// The box beside the selected column, with the two lines of
  /// [SoakChart.callout].
  void _callout(double x, double? pointY, SoakColumn column) {
    const padding = SoakChartGeometry.calloutPadding;
    final lines = SoakChart.callout(column);
    final first = _line(lines.first, palette.secondaryInk, fontFamily, 11, FontWeight.w400);
    final second = _line(lines.second, palette.ink, fontFamily, 11, FontWeight.w500);
    final width = max(first.width, second.width) + 2 * padding;
    first.dispose();
    second.dispose();
    final left = geometry.calloutLeft(x, width);
    final top = SoakChartGeometry.calloutTop(pointY);
    final box = RRect.fromRectAndRadius(Rect.fromLTWH(left, top, width, SoakChartGeometry.calloutHeight), const Radius.circular(6));
    canvas.drawRRect(box, Paint()..color = palette.surface);
    canvas.drawRRect(
      box,
      Paint()
        ..color = palette.axis
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    _text(canvas, lines.first, left + padding, top + 15, _Anchor.start, palette.secondaryInk, fontFamily);
    _text(canvas, lines.second, left + padding, top + 30, _Anchor.start, palette.ink, fontFamily, weight: FontWeight.w500);
  }

  /// A disc with a cross, 12 pixels across, for a cycle whose connection
  /// failed. [outline] is the colour behind it.
  void _connectionMarker(double x, double y, Color outline) {
    final centre = Offset(x, y);
    canvas.drawCircle(centre, 6, Paint()..color = palette.connectionFailed);
    canvas.drawCircle(
      centre,
      6,
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    final cross = Paint()
      ..color = palette.surface
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(x - 2.4, y - 2.4), Offset(x + 2.4, y + 2.4), cross);
    canvas.drawLine(Offset(x + 2.4, y - 2.4), Offset(x - 2.4, y + 2.4), cross);
  }

  /// A triangle for a cycle whose command failed. The two markers differ in
  /// shape, so they can be told apart without their colours.
  void _commandMarker(double x, double y, Color outline) {
    final triangle = Path()
      ..moveTo(x, y - 5.8)
      ..lineTo(x + 6.4, y + 5.6)
      ..lineTo(x - 6.4, y + 5.6)
      ..close();
    canvas.drawPath(triangle, Paint()..color = palette.commandFailed);
    canvas.drawPath(
      triangle,
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _lineBetween(double x1, double y1, double x2, double y2, Color colour) => canvas.drawLine(
      Offset(x1, y1),
      Offset(x2, y2),
      Paint()
        ..color = colour
        ..strokeWidth = 1);
}
