// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import '../domain/rssi_history.dart';

/// The colour of each slot of [RssiColours] in the light theme, in slot
/// order: eight hues that stay distinct from their neighbours under the
/// common colour vision deficiencies.
const rssiSeriesLight = [
  Color(0xFF257DE0),
  Color(0xFFF47230),
  Color(0xFF00B894),
  Color(0xFFF2A600),
  Color(0xFFEE7FAC),
  Color(0xFF008A17),
  Color(0xFF6A4CE2),
  Color(0xFFEC4647),
];

/// The same hues at the lightness that the dark theme's surface needs.
const rssiSeriesDark = [
  Color(0xFF338CED),
  Color(0xFFE76624),
  Color(0xFF00A888),
  Color(0xFFD28E05),
  Color(0xFFE24D8B),
  Color(0xFF0AAC23),
  Color(0xFF9887EF),
  Color(0xFFEB6263),
];

/// The colours of the slots of [RssiColours] in the theme's brightness.
List<Color> rssiSeriesColours(ThemeData theme) => theme.brightness == Brightness.dark ? rssiSeriesDark : rssiSeriesLight;

/// The Signal strength card of the device list page: the graph of [history],
/// one line for each device over the last [RssiHistory.window], on a fixed
/// scale from [RssiHistory.weakest] to [RssiHistory.strongest].
///
/// Every device is drawn. A room can hold twenty devices and there are eight
/// colours that can be told apart, so a line is grey until the user colours
/// it with the [RssiMarker] of the device's row. The graph prints no device
/// names. The marker in a device's row has the colour of its line, and a name
/// at the end of a line would move with every reading. The graph is not
/// shared.
class RssiCard extends StatelessWidget {
  const RssiCard({super.key, required this.history, required this.colours});

  final RssiHistory history;
  final RssiColours colours;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final secondary = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final devices = history.devices.length;
    return Card(
      key: const ValueKey('rssi-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('Signal strength', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Semantics(
            container: true,
            label: 'Signal strength of $devices ${devices == 1 ? 'device' : 'devices'} over the last ${RssiHistory.window.inSeconds} seconds',
            image: true,
            child: CustomPaint(
              key: const ValueKey('rssi-chart'),
              size: const Size(double.infinity, RssiPainter.height),
              painter: RssiPainter(
                history: history,
                colours: colours,
                series: rssiSeriesColours(theme),
                surface: theme.cardTheme.color ?? scheme.surfaceContainerLow,
                secondaryInk: scheme.onSurfaceVariant,
                grid: scheme.outlineVariant,
                axis: scheme.outline,
                fontFamily: secondary?.fontFamily,
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// The marker at the start of a device's row in the device list: an outlined
/// ring while the device's line in the signal strength graph is grey, and a
/// disc in the line's colour once the user has coloured it. A tap calls
/// [onToggle]. The marker's `InkResponse` is inside the row's `ListTile` and
/// takes the tap, so the row's `onTap` is not called and the device's page is
/// not opened.
class RssiMarker extends StatelessWidget {
  const RssiMarker({super.key, required this.slot, required this.title, required this.onToggle});

  /// The device's slot in [RssiColours], or null when its line is grey.
  final int? slot;

  /// The title of the device's row, for the accessible label.
  final String title;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final slot = this.slot;
    final colour = slot == null ? null : rssiSeriesColours(theme)[slot];
    return Semantics(
      container: true,
      label: 'Colour the line of $title',
      button: true,
      toggled: slot != null,
      child: InkResponse(
        onTap: onToggle,
        radius: 24,
        // The tap target is 48 pixels square around a 13-pixel disc.
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colour,
                border: Border.all(color: colour ?? theme.colorScheme.onSurfaceVariant, width: 1.5),
              ),
              child: const SizedBox.square(dimension: 13),
            ),
          ),
        ),
      ),
    );
  }
}

/// Draws the signal strength graph. The grey lines are drawn first and the
/// coloured lines over them, each on a wider line of the surface colour that
/// separates it from the lines it crosses. The lines are in order of device
/// id, so that they are stacked the same way each time.
///
/// The labels are 11 logical pixels at every text size setting of the phone,
/// because the layout's distances are fixed.
class RssiPainter extends CustomPainter {
  const RssiPainter({
    required this.history,
    required this.colours,
    required this.series,
    required this.surface,
    required this.secondaryInk,
    required this.grid,
    required this.axis,
    this.fontFamily,
  });

  // The layout, in logical pixels from the top left corner. The labels of
  // the vertical axis end at gutter and the plot starts at left. right is
  // room for the disc at the end of a coloured line.
  static const gutter = 30.0;
  static const left = 38.0;
  static const right = 8.0;
  static const plotTop = 8.0;
  static const plotHeight = 120.0;
  static const labelBase = plotTop + plotHeight + 15;
  static const height = labelBase + 5;

  final RssiHistory history;
  final RssiColours colours;
  final List<Color> series;
  final Color surface;
  final Color secondaryInk;
  final Color grid;
  final Color axis;

  /// The font of the labels, which the card takes from the theme.
  final String? fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    final plotWidth = size.width - left - right;
    for (var dbm = RssiHistory.weakest; dbm < RssiHistory.strongest; dbm += 20) {
      final y = _y(dbm);
      canvas.drawLine(
        Offset(left, y),
        Offset(left + plotWidth, y),
        Paint()
          ..color = dbm == RssiHistory.weakest ? axis : grid
          ..strokeWidth = 1,
      );
      _text(canvas, '$dbm', gutter, y + 4, 1);
    }
    _text(canvas, '${RssiHistory.window.inSeconds} s ago', left, labelBase, 0);
    _text(canvas, '${RssiHistory.window.inSeconds ~/ 2} s', left + plotWidth / 2, labelBase, 0.5);
    _text(canvas, 'now', left + plotWidth, labelBase, 1);

    final now = history.taken;
    if (now == null) return;
    Offset point(RssiReading reading) => Offset(left + RssiHistory.across(reading.at, now) * plotWidth, _y(reading.dbm));
    // Adds the line of one device to path.
    void line(Path path, List<RssiReading> readings) {
      path.moveTo(point(readings.first).dx, point(readings.first).dy);
      for (final reading in readings.skip(1)) {
        path.lineTo(point(reading).dx, point(reading).dy);
      }
    }

    Paint stroke(Color colour, double width) => Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;

    final ids = history.devices.keys.toList()..sort();
    // The grey lines are one path, so that the paint's opacity is applied
    // once where two of them cross.
    final grey = secondaryInk.withValues(alpha: 0.55);
    final greyLines = Path();
    for (final id in ids) {
      if (colours.slotOf(id) != null) continue;
      final readings = history.devices[id]!;
      if (readings.length == 1) {
        // A device with one reading is a dot as wide as the line.
        greyLines.addOval(Rect.fromCircle(center: point(readings.first), radius: 0.25));
      } else {
        line(greyLines, readings);
      }
    }
    canvas.drawPath(greyLines, stroke(grey, 1));
    for (final id in ids) {
      final slot = colours.slotOf(id);
      if (slot == null) continue;
      final path = Path();
      line(path, history.devices[id]!);
      canvas.drawPath(path, stroke(surface, 5));
      canvas.drawPath(path, stroke(series[slot], 2));
    }
    // The disc at the end of a coloured line marks its latest reading. The
    // discs are drawn after every line, so no line covers one.
    for (final id in ids) {
      final slot = colours.slotOf(id);
      if (slot == null) continue;
      final last = point(history.devices[id]!.last);
      canvas.drawCircle(last, 5, Paint()..color = series[slot]);
      canvas.drawCircle(last, 5, stroke(surface, 2));
    }
  }

  @override
  bool shouldRepaint(RssiPainter oldDelegate) =>
      !identical(oldDelegate.history, history) ||
      !identical(oldDelegate.colours, colours) ||
      !identical(oldDelegate.series, series) ||
      oldDelegate.surface != surface ||
      oldDelegate.secondaryInk != secondaryInk ||
      oldDelegate.grid != grid ||
      oldDelegate.axis != axis ||
      oldDelegate.fontFamily != fontFamily;

  static double _y(int dbm) => plotTop + RssiHistory.fromTop(dbm) * plotHeight;

  /// Prints one line with its baseline at [baseline]. [anchor] is the
  /// fraction of the line's width that is left of [x]: 0, 0.5, or 1.
  void _text(Canvas canvas, String text, double x, double baseline, double anchor) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: TextStyle(color: secondaryInk, fontSize: 11, fontFamily: fontFamily)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    painter.paint(canvas, Offset(x - painter.width * anchor, baseline - painter.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
    painter.dispose();
  }
}
