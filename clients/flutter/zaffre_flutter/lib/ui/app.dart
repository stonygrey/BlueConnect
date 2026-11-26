// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/pairing_repository.dart';
import '../domain/toasts.dart';
import 'screens.dart';
import 'view_models.dart';

/// The five tabs: Devices, Noise, High, Low, and Tools. Every tab opens with no
/// device selected, and its buttons are disabled until one is. Toasts are
/// snackbars.
class ZaffreApp extends StatelessWidget {
  const ZaffreApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Zaffre Flutter',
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
  Widget build(BuildContext context) {
    final scan = context.watch<ScanViewModel>();
    return Scaffold(
      body: SafeArea(
        child: switch (scan.tab) {
          AppTab.devices => const ScanScreen(),
          AppTab.noise => const NoiseScreen(),
          AppTab.high => const CommandsScreen(Tier.high, key: ValueKey('commands-high')),
          AppTab.low => const CommandsScreen(Tier.low, key: ValueKey('commands-low')),
          AppTab.tools => const ToolsScreen(),
        },
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: scan.tab.index,
        onDestinationSelected: (index) => scan.open(AppTab.values[index]),
        destinations: const [
          NavigationDestination(key: ValueKey('tab-devices'), icon: Icon(Icons.bluetooth_searching), label: 'Devices'),
          NavigationDestination(key: ValueKey('tab-noise'), icon: Icon(Icons.lock), label: 'Noise'),
          NavigationDestination(key: ValueKey('tab-high'), icon: Icon(Icons.arrow_upward), label: 'High'),
          NavigationDestination(key: ValueKey('tab-low'), icon: Icon(Icons.arrow_downward), label: 'Low'),
          NavigationDestination(key: ValueKey('tab-tools'), icon: Icon(Icons.build), label: 'Tools'),
        ],
      ),
    );
  }
}
