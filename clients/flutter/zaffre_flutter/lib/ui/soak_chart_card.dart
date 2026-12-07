// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../domain/soak_chart.dart';
import '../domain/soak_csv.dart';
import '../domain/toasts.dart';
import 'soak_chart_painter.dart';

/// The Connect time card of the Soak test page: a caption, the Share menu,
/// the choice of graph, and the graph of [samples]. With no sample it shows a
/// line of text in place of the graph, and the Share menu is disabled.
///
/// A tap on a column of the graph of connect time against the cycle number
/// selects it, and a tap on the selected column clears the selection. The
/// selection is cleared when [samples] is another list, which is how
/// `SoakLoop` starts a run: the column that was selected in the last run is
/// not a column of the new one.
class SoakChartCard extends StatefulWidget {
  const SoakChartCard({super.key, required this.samples, required this.started, required this.deviceName});

  /// The finished cycles of the run, oldest first.
  final List<SoakSample> samples;

  /// When the run started, which names the shared files. It is null before
  /// the first run.
  final DateTime? started;

  /// The device's name as the page shows it, for the shared image.
  final String deviceName;

  @override
  State<SoakChartCard> createState() => _SoakChartCardState();
}

class _SoakChartCardState extends State<SoakChartCard> {
  SoakView _view = SoakView.overTheRun;

  /// The selected column, and how many columns the graph had at most when it
  /// was selected. A graph of another width has other columns, so the
  /// selection applies only while that number is the same.
  int? _selected;
  int _selectedLimit = 0;

  @override
  void didUpdateWidget(SoakChartCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.samples, widget.samples)) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final samples = widget.samples;
    final hasSamples = samples.isNotEmpty;
    final secondary = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(builder: (context, constraints) {
          final geometry = SoakChartGeometry(constraints.maxWidth);
          final limit = geometry.columnLimit;
          final histogram = _view == SoakView.distribution ? SoakChart.histogram(samples) : null;
          final caption = histogram == null ? SoakChart.runCaption(samples.length, limit) : SoakChart.distributionCaption(histogram);
          final note = histogram == null ? null : SoakChart.distributionNote(histogram, samples.length);
          final columns = histogram == null ? min(samples.length, limit) : 0;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Connect time', style: theme.textTheme.titleMedium),
                  Text(caption, key: const ValueKey('soak-caption'), style: secondary),
                ]),
              ),
              // The builder's context is the button's, whose rectangle is the
              // anchor of the share sheet on a tablet.
              Builder(
                builder: (button) => PopupMenuButton<String>(
                  key: const ValueKey('soak-share'),
                  icon: const Icon(Icons.share),
                  tooltip: 'Share',
                  enabled: hasSamples,
                  onSelected: (extension) => _share(button, extension),
                  itemBuilder: (_) => const [
                    PopupMenuItem(key: ValueKey('soak-share-data'), value: 'csv', child: Text('Share data (CSV)')),
                    PopupMenuItem(key: ValueKey('soak-share-image'), value: 'png', child: Text('Share image (PNG)')),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 8),
            SegmentedButton<SoakView>(
              segments: const [
                ButtonSegment(value: SoakView.overTheRun, label: Text('Duration', key: ValueKey('soak-view-run'))),
                ButtonSegment(value: SoakView.distribution, label: Text('Distribution', key: ValueKey('soak-view-distribution'))),
              ],
              selected: {_view},
              showSelectedIcon: false,
              onSelectionChanged: (selection) => setState(() => _view = selection.first),
            ),
            const SizedBox(height: 12),
            if (hasSamples) ...[
              Semantics(
                container: true,
                label: SoakChart.summary(samples),
                image: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (tap) => _tap(geometry.columnAt(tap.localPosition, columns), limit),
                  child: CustomPaint(
                    key: const ValueKey('soak-chart'),
                    size: Size(geometry.width, SoakChartGeometry.heightOf(_view)),
                    painter: SoakChartPainter(
                      samples: samples,
                      view: _view,
                      selected: _selectedLimit == limit ? _selected : null,
                      palette: SoakPalette.of(theme),
                      fontFamily: secondary?.fontFamily,
                    ),
                  ),
                ),
              ),
              if (note != null) Text(note, key: const ValueKey('soak-note'), style: secondary),
            ] else
              Text('No cycle has finished.', key: const ValueKey('soak-empty'), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ]);
        }),
      ),
    );
  }

  void _tap(int? column, int limit) {
    if (column == null) return;
    setState(() {
      _selected = _selectedLimit == limit && _selected == column ? null : column;
      _selectedLimit = limit;
    });
  }

  /// Writes the CSV file or the image of the graph now showing to a file in
  /// the temporary directory and passes the file to the platform's share
  /// sheet. The folder of the previous share is deleted first, because
  /// nothing else removes it.
  Future<void> _share(BuildContext button, String extension) async {
    final toasts = context.read<Toasts>();
    final fontFamily = Theme.of(context).textTheme.bodySmall?.fontFamily;
    final started = widget.started;
    if (started == null) return;
    final box = button.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    try {
      final Uint8List content;
      final String mimeType;
      if (extension == 'csv') {
        content = utf8.encode(SoakCsv.write(widget.samples));
        mimeType = 'text/csv';
      } else {
        content = await soakChartPng(device: widget.deviceName, started: started, samples: widget.samples, view: _view, fontFamily: fontFamily);
        mimeType = 'image/png';
      }
      final folder = Directory('${(await getTemporaryDirectory()).path}/soak');
      if (await folder.exists()) await folder.delete(recursive: true);
      await folder.create(recursive: true);
      final file = File('${folder.path}/${SoakCsv.fileName(started, extension)}');
      await file.writeAsBytes(content);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: mimeType)], sharePositionOrigin: origin));
    } catch (e) {
      toasts.error('The soak run was not shared: ${describe(e)}');
    }
  }
}
