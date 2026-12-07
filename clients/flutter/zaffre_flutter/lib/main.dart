// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'data/credential_store.dart';
import 'data/link_log_settings.dart';
import 'data/selected_device.dart';
import 'data/registration_repository.dart';
import 'domain/command_runner.dart';
import 'domain/device_session.dart';
import 'domain/firmware_update.dart';
import 'domain/link_capture.dart';
import 'domain/mcumgr_runner.dart';
import 'domain/mcumgr_sessions.dart';
import 'domain/soak_loop.dart';
import 'domain/toasts.dart';
import 'ui/app.dart';
import 'ui/screens.dart';
import 'ui/view_models.dart';

/// The Flutter client of the BlueConnect device. The object graph is built
/// here and handed to the widget tree through `provider`, as Flutter's
/// architecture guide lays out: data layer, domain objects, view models.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(buildApp());
}

Widget buildApp() {
  // The link log is created before the objects that create sessions, and it
  // sets the plaintext flag in the options they read.
  final options = ValueNotifier(const BlueConnectOptions());
  final store = SecureCredentialStore();
  final linkLog = LinkCapture(IoLog.lines, options, StoredLinkLogSettings(store))..load();
  final scanner = BackendScanner(options: options.value);
  final registrations = RegistrationRepository(store, scanner, getApplicationSupportDirectory);
  final selected = SelectedDevice(scanner, registrations);
  final toasts = Toasts();
  final session = DeviceSession(scanner, options, registrations, selected);
  final commands = CommandRunner(scanner, options, registrations, selected, session, toasts);
  final loop = SoakLoop(scanner, options, registrations, selected, session, toasts);
  final sessions = McuMgrSessions(scanner, options, registrations, selected, session);
  final update = FirmwareUpdate(sessions, commands, toasts);
  final mcuMgr = McuMgrRunner(sessions, commands, selected, update, toasts);
  // A session that ends because the device disconnected is reported, as a
  // failed command is. The device restarts during a firmware update, and the
  // update card reports that, so no toast is shown then.
  session.onLost = () {
    if (!update.isRunning) toasts.error('The connection to the device was lost.');
  };
  final scan = ScanViewModel(scanner, selected)..start();
  final navigator = GlobalKey<NavigatorState>();
  // The registrations load asynchronously. Once they are loaded, the last
  // selected registered device is selected again and its page is opened.
  registrations.load().then((_) async {
    if (await selected.restore() != null) navigator.currentState?.push(DeviceScreen.route());
  });
  return MultiProvider(
    providers: [
      Provider<Toasts>.value(value: toasts),
      ChangeNotifierProvider<RegistrationRepository>.value(value: registrations),
      ChangeNotifierProvider<SelectedDevice>.value(value: selected),
      ChangeNotifierProvider<DeviceSession>.value(value: session),
      ChangeNotifierProvider<CommandRunner>.value(value: commands),
      ChangeNotifierProvider<SoakLoop>.value(value: loop),
      ChangeNotifierProvider<FirmwareUpdate>.value(value: update),
      ChangeNotifierProvider<McuMgrRunner>.value(value: mcuMgr),
      ChangeNotifierProvider<LinkCapture>.value(value: linkLog),
      ChangeNotifierProvider<ScanViewModel>.value(value: scan),
      ChangeNotifierProvider(create: (_) => NoiseViewModel(selected, registrations, commands, loop, toasts)),
      ChangeNotifierProvider(create: (_) => LoopViewModel(selected, loop)),
    ],
    child: ZaffreApp(navigator: navigator),
  );
}
