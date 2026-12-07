// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../domain/toasts.dart';
import 'screens.dart';

/// The app's pages. The device list is the home page. A tap on a device
/// pushes its page, which lists five sections: Security, Commands, Firmware,
/// MCUmgr, and Soak test. Each section is a page pushed on top of that.
/// Toasts are snackbars.
class ZaffreApp extends StatelessWidget {
  const ZaffreApp({super.key, this.navigator});

  /// The key of the app's navigator, which `main.dart` uses to open the page
  /// of the device restored at start.
  final GlobalKey<NavigatorState>? navigator;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Zaffre Flutter',
        navigatorKey: navigator,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF0014A8), useMaterial3: true),
        darkTheme: ThemeData(colorSchemeSeed: const Color(0xFF0014A8), brightness: Brightness.dark, useMaterial3: true),
        home: const HomeScreen(),
      );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  StreamSubscription<Toast>? _toasts;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final messenger = ScaffoldMessenger.of(context);
    _toasts ??= context.read<Toasts>().messages.listen((toast) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        key: const ValueKey('toast'),
        content: Text(toast.text),
        backgroundColor: switch (toast.severity) {
          ToastSeverity.info => null,
          ToastSeverity.warning => Colors.orange.shade800,
          ToastSeverity.error => Colors.red.shade800,
        },
        duration: const Duration(seconds: 4),
        showCloseIcon: true,
      ));
    });
  }

  @override
  void dispose() {
    _toasts?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Devices')),
        body: const SafeArea(child: ScanScreen()),
      );
}
