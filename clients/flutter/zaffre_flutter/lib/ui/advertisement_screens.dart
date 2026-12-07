// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/registration_repository.dart';
import '../domain/advertisement_text.dart';
import '../domain/device_models.dart';
import '../domain/toasts.dart';
import 'view_models.dart';

/// True on Android, where AndroidScanner reports the device's address as its
/// platform id. On iOS and macOS the platform id is a CoreBluetooth
/// identifier.
bool get _platformIdIsAddress => defaultTargetPlatform == TargetPlatform.android;

const _mono = TextStyle(fontFamily: 'monospace');
const _darkText = Color(0xFF141218);
const _headerBorder = Color(0xFF79747E);
const _headerText = Color(0xFFCAC4D0);

/// The fill of a byte cell and a legend swatch. Every fill is light, so the
/// cell's text is [_darkText] on all but the length and type bytes.
Color _fill(ByteRole role) => switch (role) {
  ByteRole.header => const Color(0xFF36343B),
  ByteRole.flags || ByteRole.uuid => const Color(0xFF9EC5FF),
  ByteRole.company => const Color(0xFFC4B5FD),
  ByteRole.status => const Color(0xFFF2C14E),
  ByteRole.version => const Color(0xFFA8D58A),
  ByteRole.lowToken || ByteRole.name => const Color(0xFF7FD8C8),
  ByteRole.highToken => const Color(0xFFF5A3C7),
  ByteRole.other => const Color(0xFFCFD8DC),
  ByteRole.unused => Colors.transparent,
};

/// The part of a device list row that the row's chevron button expands: the
/// decoded advertisement in two columns, then the Raw and All fields
/// buttons. Raw is shown only when the platform reported the bytes.
class AdvertisementSummary extends StatelessWidget {
  const AdvertisementSummary(this.advertisement, {super.key});

  final Advertisement advertisement;

  @override
  Widget build(BuildContext context) {
    final text = AdvertisementText(advertisement, now: DateTime.now(), hasAddress: _platformIdIsAddress);
    return Padding(
      key: ValueKey('adv-summary-${advertisement.id}'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 1),
          const SizedBox(height: 8),
          _Rows(text.summary(), labelWidth: 112, key: const ValueKey('adv-summary')),
          const SizedBox(height: 4),
          Row(
            children: [
              if (text.payloads().isNotEmpty)
                TextButton(
                  key: const ValueKey('adv-raw'),
                  onPressed: () => Navigator.of(context).push(AdvertisementScreen.route(advertisement.id, raw: true)),
                  child: const Text('Raw'),
                ),
              TextButton(
                key: ValueKey('all-fields-${advertisement.id}'),
                onPressed: () => Navigator.of(context).push(AdvertisementScreen.route(advertisement.id)),
                child: const Text('All fields'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Label and value rows in two columns.
class _Rows extends StatelessWidget {
  const _Rows(this.rows, {this.labelWidth = 128, super.key});

  final List<FieldRow> rows;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: labelWidth,
                  child: Text(row.label, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
                ),
                Expanded(
                  child: Text(row.value, key: ValueKey('field-${row.label}'), style: row.mono ? _mono : null),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The Advertisement screen of the device with [id], decoded or as bytes. The
/// segmented button at the top switches between the two, and is shown only
/// when the platform reported the bytes. The screen follows the device's
/// live advertisement at the device list's sampling rate. The device need
/// not be the selected one.
class AdvertisementScreen extends StatefulWidget {
  const AdvertisementScreen(this.id, {this.raw = false, super.key});

  final String id;

  /// True to open on the bytes.
  final bool raw;

  static Route<void> route(String id, {bool raw = false}) =>
      MaterialPageRoute(builder: (_) => AdvertisementScreen(id, raw: raw));

  @override
  State<AdvertisementScreen> createState() => _AdvertisementScreenState();
}

class _AdvertisementScreenState extends State<AdvertisementScreen> {
  late bool _raw = widget.raw;

  @override
  Widget build(BuildContext context) {
    final scan = context.watch<ScanViewModel>();
    final registrations = context.watch<RegistrationRepository>();
    final advertisement = scan.advertisement(widget.id);
    final theme = Theme.of(context);
    final subtitle = advertisement == null
        ? registrations.device(widget.id)?.name ?? widget.id
        : DeviceModels.title(advertisement.localName, advertisement.model, registrations.device(advertisement.id)?.name);
    final text = advertisement == null
        ? null
        : AdvertisementText(advertisement, now: DateTime.now(), hasAddress: _platformIdIsAddress);
    final payloads = text?.payloads() ?? const <Payload>[];
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Advertisement', key: ValueKey('page-title')),
            Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
      body: SafeArea(
        child: text == null
            ? const Center(child: Text('The device is not advertising.'))
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (payloads.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: false, label: Text('Decoded', key: ValueKey('adv-view-decoded'))),
                          ButtonSegment(value: true, label: Text('Raw', key: ValueKey('adv-view-raw'))),
                        ],
                        selected: {_raw && payloads.isNotEmpty},
                        onSelectionChanged: (selection) => setState(() => _raw = selection.single),
                      ),
                    ),
                  if (_raw && payloads.isNotEmpty)
                    ..._rawContent(context, payloads)
                  else
                    ..._decodedContent(text, payloads),
                ],
              ),
      ),
    );
  }

  List<Widget> _decodedContent(AdvertisementText text, List<Payload> payloads) {
    final cards = text.fieldCards();
    return [
      _Section('Reception', child: _Card(_Rows(text.reception()))),
      _Section('Identity', child: _Card(_Rows(text.identity()))),
      for (final payload in payloads)
        _Section(
          payload.title,
          right: payload.size,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final card in payload.structures) _FieldCardView(card)],
          ),
        ),
      if (cards.isNotEmpty)
        _Section(
          'Advertised fields',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final card in cards) _FieldCardView(card)],
          ),
        ),
    ];
  }

  List<Widget> _rawContent(BuildContext context, List<Payload> payloads) {
    final text = AdvertisementText.hex(payloads);
    return [
      for (final payload in payloads) _PayloadGrid(payload),
      // A screen too narrow for both buttons puts Share on a row of its own.
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton(
            key: const ValueKey('adv-copy'),
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
            child: const Text('Copy as hex'),
          ),
          // The builder's context is the button's, whose rectangle is the
          // anchor of the share sheet on a tablet.
          Builder(
            builder: (button) => OutlinedButton(
              key: const ValueKey('adv-share'),
              onPressed: () => _share(button, text),
              child: const Text('Share'),
            ),
          ),
        ],
      ),
    ];
  }

  /// Writes [text] to a file in the temporary directory and passes the file
  /// to the platform's share sheet. The folder of the previous share is
  /// deleted first.
  Future<void> _share(BuildContext button, String text) async {
    final toasts = button.read<Toasts>();
    final box = button.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    try {
      final folder = Directory('${(await getTemporaryDirectory()).path}/advertisement');
      if (await folder.exists()) await folder.delete(recursive: true);
      await folder.create(recursive: true);
      final file = File('${folder.path}/${AdvertisementText.fileName(DateTime.now())}');
      await file.writeAsString('$text\n');
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/plain')],
          sharePositionOrigin: origin,
        ),
      );
    } catch (e) {
      toasts.error('The advertisement was not shared: ${describe(e)}');
    }
  }
}

/// A section: its header in the primary colour with [right] at its end, and
/// its content.
class _Section extends StatelessWidget {
  const _Section(this.title, {required this.child, this.right});

  final String title;
  final String? right;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(title, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
                ),
                if (right != null)
                  Text(right!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), child: child),
  );
}

/// One AD structure or parsed field: its title, its type and offsets where
/// it has them, and the body of its kind.
class _FieldCardView extends StatelessWidget {
  const _FieldCardView(this.card);

  final FieldCard card;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final body = switch (card) {
      ManufacturerCard card => _manufacturer(card, muted),
      FlagsCard(:final value, :final bits) => [
        Text(value, style: _mono),
        for (final bit in bits) Text(bit, style: muted),
      ],
      ValuesCard(:final values, :final mono) => [for (final value in values) Text(value, style: mono ? _mono : null)],
    };
    return _Card(
      key: const ValueKey('adv-structure'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(card.title, key: ValueKey('card-${card.title}'), style: theme.textTheme.titleMedium),
              ),
              if (card.position != null)
                Flexible(
                  child: Text(
                    card.position!,
                    textAlign: TextAlign.end,
                    style: _mono.merge(muted).copyWith(fontSize: 12),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ...body,
        ],
      ),
    );
  }

  static List<Widget> _manufacturer(ManufacturerCard card, TextStyle? muted) => [
    _Part('Company id', card.companyRange, child: Text(card.companyId)),
    if (card.rest != null) _Part('Data', null, child: Text(card.rest!, style: _mono)),
    if (card.status != null) _Part('Status', card.statusRange, child: _StatusView(card.status!)),
    if (card.formatVersion != null) _Part('Format version', card.versionRange, child: Text(card.formatVersion!)),
    for (final token in card.tokens) _Part(token.title, token.range, child: _TokenView(token)),
  ];
}

/// A part of the manufacturer data: a label, its offsets on the right, and
/// its content.
class _Part extends StatelessWidget {
  const _Part(this.label, this.range, {required this.child});

  final String label;
  final String? range;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: muted)),
              if (range != null)
                Flexible(
                  child: Text(range!, textAlign: TextAlign.end, style: _mono.merge(muted).copyWith(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 4),
          child,
        ],
      ),
    );
  }
}

/// The status byte drawn as eight cells, bit 7 first, coloured by field:
/// the model bits, the reserved bits, and the two slot bits.
class _StatusView extends StatelessWidget {
  const _StatusView(this.status);

  final StatusText status;

  static ByteRole _role(int bit) => switch (bit) {
    >= 5 => ByteRole.status,
    >= 2 => ByteRole.header,
    _ => ByteRole.lowToken,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(status.hex, key: const ValueKey('status-hex'), style: _mono),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < 8; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: Column(
                    children: [
                      Text('${7 - i}', style: muted),
                      const SizedBox(height: 2),
                      SizedBox(height: 34, child: _ByteCell(_role(7 - i), '${status.bits[i]}')),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _Rows(status.rows, labelWidth: 76),
      ],
    );
  }
}

class _TokenView extends StatelessWidget {
  const _TokenView(this.token);

  final TokenText token;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(width: 52, child: Text('Nonce', style: muted)),
            Text(token.nonce, style: _mono),
          ],
        ),
        Row(
          children: [
            SizedBox(width: 52, child: Text('Tag', style: muted)),
            Text(token.tag, style: _mono),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          key: const ValueKey('adv-token-result'),
          children: [
            if (token.matches)
              const Padding(
                padding: EdgeInsets.only(right: 6),
                child: Icon(Icons.check, size: 16, color: Colors.green),
              ),
            Expanded(child: Text(token.verdict, style: muted)),
          ],
        ),
      ],
    );
  }
}

/// One payload as bytes: its title and size, the byte grid, and the legend.
class _PayloadGrid extends StatelessWidget {
  const _PayloadGrid(this.payload);

  final Payload payload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      key: const ValueKey('adv-grid'),
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: Text(payload.title, style: theme.textTheme.titleMedium)),
                  Text(payload.size, style: muted),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Eight cells to a row, each row led by the offset of its first byte.
            for (var rowStart = 0; rowStart < payload.cells; rowStart += 8)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 26,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 2),
                        child: Text(
                          '$rowStart',
                          textAlign: TextAlign.end,
                          style: _mono.merge(muted).copyWith(fontSize: 11),
                        ),
                      ),
                    ),
                    for (var i = rowStart; i < rowStart + 8; i++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: SizedBox(
                            height: 34,
                            child: i < payload.cells
                                ? _ByteCell(
                                    payload.roles[i],
                                    i < payload.bytes.length ? AdvertisementText.hex8(payload.bytes[i]) : '',
                                  )
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            for (final entry in payload.legend)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 7),
                child: Row(
                  children: [
                    SizedBox(width: 14, height: 14, child: _ByteCell(entry.role, '', corner: 3)),
                    SizedBox(
                      width: 80,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(entry.offsets, style: _mono.merge(muted).copyWith(fontSize: 13)),
                      ),
                    ),
                    Expanded(child: Text(entry.label, style: theme.textTheme.bodySmall)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One byte cell, or a legend swatch with [corner] 3. An unused cell is a
/// dashed outline.
class _ByteCell extends StatelessWidget {
  const _ByteCell(this.role, this.hex, {this.corner = 6});

  final ByteRole role;
  final String hex;
  final double corner;

  @override
  Widget build(BuildContext context) {
    final text = Center(
      child: Text(
        hex,
        style: _mono.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: role == ByteRole.header ? _headerText : _darkText,
        ),
      ),
    );
    if (role == ByteRole.unused) {
      return CustomPaint(painter: _DashedOutline(corner), child: text);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _fill(role),
        borderRadius: BorderRadius.circular(corner),
        border: role == ByteRole.header ? Border.all(color: _headerBorder) : null,
      ),
      child: text,
    );
  }
}

/// A rounded rectangle outline drawn in dashes 4 long with gaps of 3.
class _DashedOutline extends CustomPainter {
  const _DashedOutline(this.corner);

  final double corner;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = _headerBorder
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final outline = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(corner)).deflate(0.5));
    for (final metric in outline.computeMetrics()) {
      for (var distance = 0.0; distance < metric.length; distance += 7) {
        canvas.drawPath(metric.extractPath(distance, distance + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedOutline oldDelegate) => oldDelegate.corner != corner;
}
