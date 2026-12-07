// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show ExpansibleController;

import '../data/selected_device.dart';
import '../data/registration_repository.dart';
import '../domain/application_commands.dart';
import '../domain/command_runner.dart';
import '../domain/rssi_history.dart';
import '../domain/soak_loop.dart';
import '../domain/toasts.dart';

/// The device list, sampled from the scanner every 500 ms. Devices that
/// advertise a serial number come first, by name, and the rest follow by id.
/// The same timer adds to [history], which the signal strength graph draws.
final class ScanViewModel extends ChangeNotifier {
  ScanViewModel(this._scanner, this._selected);

  final BleScanner _scanner;
  final SelectedDevice _selected;
  List<Advertisement> devices = const [];
  String? scanFailure;
  Timer? _sampling;

  /// The signal strength of each device over the last minute. [RssiHistory.add]
  /// returns the same history until a second has passed, so the graph is
  /// drawn once a second and not at every sampling.
  RssiHistory history = RssiHistory.empty;

  /// Which devices have a coloured line in the signal strength graph. A
  /// row's marker shows its device's colour.
  RssiColours colours = RssiColours.empty;

  /// Gives the device's line a colour, or makes it grey again.
  void toggleColour(String id) {
    colours = colours.toggle(id);
    notifyListeners();
  }

  /// True when the device's advertised token for the slot (0 for low, 1 for
  /// high) verifies under this app's token key for that device and slot. Only
  /// a device that has this app's key pinned in the slot can produce the
  /// token. The registration stored in the app is not consulted, so a slot that was
  /// cleared or taken by another client is not marked.
  bool verifies(Advertisement device, int slot) => _scanner.identityKeys
      .any((key) => key.deviceId == device.id && key.slot == slot && key.matches(device.identityTokens));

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
      history = history.add(DateTime.now(), devices.map((device) => (id: device.id, dbm: device.rssi.valueDbm, heard: device.timestamp)));
      _selected.refreshModel();
      notifyListeners();
    });
  }

  void select(Advertisement device) => _selected.select(device.id, device.localName);

  /// The expansion controller of each row of the device list, by device id.
  /// The rows' [Expansible] widgets are rebuilt at every sampling and are
  /// disposed when they scroll out of the list, so the view model keeps the
  /// controllers. A recognized device keeps its id when its address changes,
  /// so its row stays expanded. Any number of rows can be expanded, and
  /// expansion does not change the selection.
  final Map<String, ExpansibleController> _expansions = {};

  /// The expansion controller of the row of the device with [id].
  ExpansibleController expansion(String id) => _expansions.putIfAbsent(id, ExpansibleController.new);

  /// True when the row of the device with [id] shows the advertisement summary.
  bool isExpanded(String id) => _expansions[id]?.isExpanded ?? false;

  /// The device's advertisement in the scan list; null when it is not listed.
  Advertisement? advertisement(String? id) => devices.where((d) => d.id == id).firstOrNull;

  /// True when the device with [id] is in the scan list.
  bool isAdvertising(String? id) => devices.any((d) => d.id == id);

  @override
  void dispose() {
    _sampling?.cancel();
    for (final controller in _expansions.values) {
      controller.dispose();
    }
    super.dispose();
  }
}

/// The Security and Commands pages: the registrations with the selected device
/// and the command actions, per tier.
final class NoiseViewModel extends ChangeNotifier {
  NoiseViewModel(this.selected, this.registrations, this.commands, this.loop, this._toasts) {
    for (final tier in Tier.values) {
      intervalInput[tier] = '100';
    }
  }

  final SelectedDevice selected;
  final RegistrationRepository registrations;
  final CommandRunner commands;
  final SoakLoop loop;
  final Toasts _toasts;

  /// The advertising interval in milliseconds that the next Write sends, per
  /// tier page. A Read or a Write replaces it with the interval the device
  /// returned.
  final Map<Tier, String> intervalInput = {};

  /// Commands and registration are allowed when a device is selected, the
  /// credentials are loaded, nothing else is running, and the loop is stopped.
  bool get canRun => selected.id != null && canScan;

  /// A QR can be scanned with no device selected, because an SGNK1
  /// credential names its device.
  bool get canScan => registrations.isLoaded && !commands.isBusy && !loop.isRunning;

  Future<void> register(Tier tier) => commands.register(tier);

  Future<void> unregister(Tier tier) => commands.unregister(tier);

  /// A scanned SGNK1 or SGNE1 payload for the tier's card.
  Future<void> provision(Tier tier, String text) => commands.provision(tier, text);

  Future<void> readTemperature(Tier tier) async {
    final celsius = await commands.run(tier, (v) => v.getTemperature());
    // The sensor's step is 0.25 °C, which two decimal places show.
    if (celsius != null) _toasts.info('Temperature ${celsius.toStringAsFixed(2)} °C');
  }

  Future<void> readInterval(Tier tier) async {
    final interval = await commands.run(tier, (v) => v.getAdvertisingInterval());
    if (interval != null) {
      intervalInput[tier] = interval.toString();
      notifyListeners();
      _toasts.info('Advertising interval $interval ms');
    }
  }

  /// The device holds the limits and refuses a value outside them. Only text
  /// that is not a whole number is refused here, because it cannot be sent.
  Future<void> writeInterval(Tier tier) async {
    final milliseconds = int.tryParse(intervalInput[tier]!.trim());
    if (milliseconds == null || milliseconds < 0 || milliseconds > 0xFFFFFFFF) {
      _toasts.error('The advertising interval must be a whole number of milliseconds.');
      return;
    }
    final interval = await commands.run(tier, (v) => v.setAdvertisingInterval(milliseconds));
    if (interval != null) {
      intervalInput[tier] = interval.toString();
      notifyListeners();
      _toasts.info('Advertising interval is now $interval ms');
    }
  }
}

/// The Soak test page.
final class LoopViewModel extends ChangeNotifier {
  LoopViewModel(this.selected, this.loop);

  final SelectedDevice selected;
  final SoakLoop loop;

  Future<void> start() => loop.start();

  Future<void> stop() => loop.stop();
}
