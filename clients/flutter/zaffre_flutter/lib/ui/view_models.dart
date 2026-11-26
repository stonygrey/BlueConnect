// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import '../data/selected_device.dart';
import '../data/pairing_repository.dart';
import '../domain/command_runner.dart';
import '../domain/soak_loop.dart';
import '../domain/toasts.dart';

/// The five tabs, in the order they are shown.
enum AppTab { devices, noise, high, low, tools }

/// The Devices tab and the open tab. The device list is sampled from the
/// scanner every 500 ms. Devices that advertise a serial number come first,
/// by name, and the rest follow by id.
final class ScanViewModel extends ChangeNotifier {
  ScanViewModel(this._scanner, this._selected);

  final BleScanner _scanner;
  final SelectedDevice _selected;
  List<Advertisement> devices = const [];
  String? scanFailure;
  AppTab tab = AppTab.devices;
  Timer? _sampling;

  void open(AppTab value) {
    tab = value;
    notifyListeners();
  }

  /// True when the device's advertised token for the slot (0 for low, 1 for
  /// high) verifies under this app's token key for that device and slot. Only
  /// a device that has this app's key pinned in the slot can produce the
  /// token. The pairing stored in the app is not consulted, so a slot that was
  /// cleared or taken by another client is not marked.
  bool verifies(Advertisement device, int slot) => _scanner.identityKeys
      .any((key) => key.deviceId == device.id && key.slot == slot && key.matches(device.identityTokens));

  /// The app opens on the commands of the paired device it last worked with.
  /// With no such device it stays on the device list.
  void openRestored(PairedDevice? device) {
    if (device?.high != null) {
      open(AppTab.high);
    } else if (device?.low != null) {
      open(AppTab.low);
    }
  }

  Future<void> start() async {
    try {
      await _scanner.start();
    } catch (e) {
      scanFailure = describe(e);
      notifyListeners();
      return;
    }
    const anonymous = BlueConnectConstants.anonymousDeviceName;
    _sampling = Timer.periodic(const Duration(milliseconds: 500), (_) {
      devices = _scanner.peripherals.toList()
        ..sort((a, b) {
          final aNamed = a.localName != anonymous;
          final bNamed = b.localName != anonymous;
          if (aNamed != bNamed) return aNamed ? -1 : 1;
          final byName = aNamed ? a.localName.compareTo(b.localName) : 0;
          return byName != 0 ? byName : a.id.compareTo(b.id);
        });
      notifyListeners();
    });
  }

  /// Selects the device and opens the Noise tab, which shows the pairings
  /// with it.
  void select(Advertisement device) {
    _selected.select(device.id, device.localName);
    open(AppTab.noise);
  }

  /// True when the device with [id] is in the scan list.
  bool isAdvertising(String? id) => devices.any((d) => d.id == id);

  @override
  void dispose() {
    _sampling?.cancel();
    super.dispose();
  }
}

/// The Noise tab and the Low and High tabs: the pairings with the selected
/// device and the command actions, per tier.
final class NoiseViewModel extends ChangeNotifier {
  NoiseViewModel(this.selected, this.pairings, this.commands, this.loop, this._toasts) {
    for (final tier in Tier.values) {
      serialInput[tier] = _randomSerial();
      echoInput[tier] = 'Hello, Verdigris!';
    }
  }

  final SelectedDevice selected;
  final PairingRepository pairings;
  final CommandRunner commands;
  final SoakLoop loop;
  final Toasts _toasts;
  final Map<Tier, String> serialInput = {};
  final Map<Tier, String> echoInput = {};
  final _random = Random();

  /// Commands and pairing are allowed when a device is selected, the
  /// credentials are loaded, nothing else is running, and the loop is stopped.
  bool get canRun => selected.id != null && canScan;

  /// A QR can be scanned with no device selected, because an SGNK1
  /// credential names its device.
  bool get canScan => pairings.isLoaded && !commands.isBusy && !loop.isRunning;

  Future<void> pair(Tier tier) => commands.pair(tier);

  Future<void> unpair(Tier tier) => commands.unpair(tier);

  /// A scanned SGNK1 or SGNE1 payload for the tier's card.
  Future<void> provision(Tier tier, String text) => commands.provision(tier, text);

  Future<void> readSerial(Tier tier) async {
    final name = await commands.run(tier, (v) => v.getSerialNumber());
    if (name != null) _toasts.info("Advertising as '$name'");
  }

  Future<void> writeSerial(Tier tier) async {
    final serial = int.tryParse(serialInput[tier]!.trim());
    if (serial == null || serial < 1 || serial > 65535) {
      _toasts.error('Serial number must be a whole number from 1 to 65535.');
      return;
    }
    final name = await commands.run(tier, (v) => v.setSerialNumber(serial));
    if (name != null) {
      _toasts.info("Now advertising as '$name'");
      serialInput[tier] = _randomSerial();
      notifyListeners();
    }
  }

  Future<void> readLed(Tier tier) => commands.readLed(tier);

  Future<void> tapLed(Tier tier) => commands.tapLed(tier);

  Future<void> echo(Tier tier) async {
    final payload = Uint8List.fromList(utf8.encode(echoInput[tier]!));
    final reply = await commands.run(tier, (v) => v.echo(payload));
    if (reply != null) {
      final text = utf8.decode(reply, allowMalformed: true);
      if (text.isNotEmpty) _toasts.info(text);
    }
  }

  String _randomSerial() => (1 + _random.nextInt(65535)).toString();
}

/// The soak loop card of the Tools tab.
final class LoopViewModel extends ChangeNotifier {
  LoopViewModel(this.selected, this.loop);

  final SelectedDevice selected;
  final SoakLoop loop;

  Future<void> start() => loop.start();

  Future<void> stop() => loop.stop();
}
