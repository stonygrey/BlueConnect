// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/selected_device.dart';
import '../domain/command_runner.dart';
import '../domain/firmware_update.dart';
import '../domain/soak_loop.dart';

/// The firmware update card of the Firmware page: the version the device runs,
/// the image file to send, and the update's progress. The device accepts an
/// update only on a high privilege session, so the buttons need a high
/// registration.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context) {
    final update = context.watch<FirmwareUpdate>();
    final selected = context.watch<SelectedDevice>();
    final busy = context.watch<CommandRunner>().isBusy || context.watch<SoakLoop>().isRunning;
    final registered = selected.registered?.high != null;
    final canRun = registered && !busy;
    final image = update.image;
    final progress = update.progress;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Firmware update', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text('Device: ${update.deviceVersion ?? 'version not read yet'}', key: const ValueKey('update-device-version')),
          Text(
            image == null ? 'Image: none chosen' : 'Image: ${image.name}, version ${image.version}, ${image.bytes.length} bytes',
            key: const ValueKey('update-image'),
          ),
          const SizedBox(height: 8),
          Row(children: [
            OutlinedButton(key: const ValueKey('update-read'), onPressed: canRun ? update.readVersion : null, child: const Text('Read version')),
            const SizedBox(width: 8),
            OutlinedButton(key: const ValueKey('update-choose'), onPressed: update.isRunning ? null : () => _choose(update), child: const Text('Choose image')),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            FilledButton(key: const ValueKey('update-start'), onPressed: canRun && image != null ? update.start : null, child: const Text('Update')),
            const SizedBox(width: 8),
            OutlinedButton(key: const ValueKey('update-cancel'), onPressed: update.isRunning ? update.cancel : null, child: const Text('Cancel')),
          ]),
          if (progress != null) Padding(padding: const EdgeInsets.only(top: 8), child: LinearProgressIndicator(key: const ValueKey('update-progress'), value: progress)),
          if (update.status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(update.status, key: const ValueKey('update-status'))),
          if (!registered) const Padding(padding: EdgeInsets.only(top: 8), child: Text('An update needs a high privilege registration with the device.', style: TextStyle(fontSize: 12))),
        ]),
      ),
    );
  }

  /// Shows the platform's file picker and passes the chosen file to [update].
  Future<void> _choose(FirmwareUpdate update) async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    await update.choose(files.first.name, await files.first.readAsBytes());
  }
}
