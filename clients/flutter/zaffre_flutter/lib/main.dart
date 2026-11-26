// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'data/credential_store.dart';
import 'data/selected_device.dart';
import 'data/pairing_repository.dart';
import 'domain/command_runner.dart';
import 'domain/firmware_update.dart';
import 'domain/soak_loop.dart';
import 'domain/toasts.dart';
import 'ui/app.dart';
import 'ui/view_models.dart';

/// The Flutter client of the Verdigris device. The object graph is built
/// here and handed to the widget tree through `provider`, as Flutter's
/// architecture guide lays out: data layer, domain objects, view models.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(buildApp());
}

Widget buildApp() {
  const options = BlueConnectOptions();
  final scanner = BackendScanner(options: options);
  final pairings = PairingRepository(SecureCredentialStore(), scanner, getApplicationSupportDirectory);
  final selected = SelectedDevice(scanner, pairings);
  final toasts = Toasts();
  final commands = CommandRunner(scanner, options, pairings, selected, toasts);
  final loop = SoakLoop(scanner, options, pairings, selected);
  final update = FirmwareUpdate(scanner, options, pairings, selected, commands);
  final scan = ScanViewModel(scanner, selected)..start();
  // The pairings load asynchronously. Once they are loaded, the last
  // selected paired device is selected again and its command tab is opened.
  pairings.load().then((_) async => scan.openRestored(await selected.restore()));
  return MultiProvider(
    providers: [
      Provider<Toasts>.value(value: toasts),
      ChangeNotifierProvider<PairingRepository>.value(value: pairings),
      ChangeNotifierProvider<SelectedDevice>.value(value: selected),
      ChangeNotifierProvider<CommandRunner>.value(value: commands),
      ChangeNotifierProvider<SoakLoop>.value(value: loop),
      ChangeNotifierProvider<FirmwareUpdate>.value(value: update),
      ChangeNotifierProvider<ScanViewModel>.value(value: scan),
      ChangeNotifierProvider(create: (_) => NoiseViewModel(selected, pairings, commands, loop, toasts)),
      ChangeNotifierProvider(create: (_) => LoopViewModel(selected, loop)),
    ],
    child: const ZaffreApp(),
  );
}
