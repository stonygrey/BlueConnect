// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../domain/link_capture.dart';
import '../domain/toasts.dart';

/// The link log card of the device page: the switch, the amount of text the
/// log holds, and the Export, Clear, and Size controls. Export and Clear are
/// disabled while the log holds no line.
class LinkLogCard extends StatelessWidget {
  const LinkLogCard({super.key});

  @override
  Widget build(BuildContext context) {
    final log = context.watch<LinkCapture>();
    final holdsLines = log.lineCount > 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Link log', style: Theme.of(context).textTheme.titleMedium)),
            Text(log.isEnabled ? 'On' : 'Off'),
            const SizedBox(width: 8),
            Switch(key: const ValueKey('link-log-enabled'), value: log.isEnabled, onChanged: log.setEnabled),
          ]),
          const Text('Keeps the most recent traffic of every device, with requests and responses decrypted.', style: TextStyle(fontSize: 12)),
          const SizedBox(height: 8),
          Text(log.usageText, key: const ValueKey('link-log-usage')),
          const SizedBox(height: 8),
          // The buttons are at the left of the row and the size is at the
          // right. On a screen too narrow for both, the size moves to a row
          // of its own.
          SizedBox(
            width: double.infinity,
            child: Wrap(spacing: 8, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                // The builder's context is the button's, whose rectangle is
                // the anchor of the share sheet on a tablet.
                Builder(
                  builder: (button) => OutlinedButton(
                    key: const ValueKey('link-log-export'),
                    onPressed: holdsLines ? () => _export(button, log) : null,
                    child: const Text('Export'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(key: const ValueKey('link-log-clear'), onPressed: holdsLines ? log.clear : null, child: const Text('Clear')),
              ]),
              Row(mainAxisSize: MainAxisSize.min, children: [
                const Text('Size'),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  key: const ValueKey('link-log-size'),
                  value: log.capacity,
                  items: [
                    for (final capacity in LinkCapture.capacities) DropdownMenuItem(value: capacity, child: Text(LinkCapture.capacityText(capacity))),
                  ],
                  onChanged: (capacity) {
                    if (capacity != null) log.setCapacity(capacity);
                  },
                ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }

  /// Writes the log to a file in the temporary directory and passes the file
  /// to the platform's share sheet. The folder of the previous export is
  /// deleted first, because an export is as long as the capacity, up to
  /// 32 MB, and nothing else removes one.
  Future<void> _export(BuildContext button, LinkCapture log) async {
    final toasts = button.read<Toasts>();
    final box = button.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    try {
      final folder = Directory('${(await getTemporaryDirectory()).path}/link-log');
      if (await folder.exists()) await folder.delete(recursive: true);
      await folder.create(recursive: true);
      final file = File('${folder.path}/${LinkCapture.fileName(DateTime.now())}');
      await file.writeAsBytes(log.export());
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'text/plain')], sharePositionOrigin: origin));
    } catch (e) {
      toasts.error('The link log was not exported: ${describe(e)}');
    }
  }
}
