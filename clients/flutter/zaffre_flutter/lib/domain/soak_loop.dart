// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import '../data/registration_repository.dart';
import '../data/selected_device.dart';
import 'device_session.dart';
import 'mcumgr_client.dart';
import 'mcumgr_commands.dart';
import 'noise_mcumgr_link.dart';
import 'soak_chart.dart';
import 'toasts.dart';

/// The soak loop of the Soak test page: connect, send MCUmgr's os echo, and
/// close the session, repeatedly, against the selected device. The device runs the
/// `McuMgr` command only in the high tier, so the loop needs the high-tier
/// registration. Each cycle looks the device up again, so the loop
/// continues across address changes. Starting the loop closes the session the
/// user opened on the device's page, because each cycle makes its own
/// connection. Dart has no task cancellation, so [stop]
/// raises a flag that the loop checks between steps.
///
/// Each finished cycle adds a [SoakSample] to [samples]. [stop] waits for the
/// cycle in progress to finish, so that cycle has a sample too.
final class SoakLoop extends ChangeNotifier {
  SoakLoop(this._scanner, this._options, this._registrations, this._selected, this._session, this._toasts);

  final BleScanner _scanner;
  /// The options a session is created with, read when one is created. The
  /// link log changes the value.
  final ValueListenable<BlueConnectOptions> _options;
  final RegistrationRepository _registrations;
  final SelectedDevice _selected;
  final DeviceSession _session;
  final Toasts _toasts;
  final _random = Random();

  bool isRunning = false;
  String deviceName = '';
  int tests = 0;
  int connectionFailures = 0;
  int commandFailures = 0;
  double? minConnectMs;
  double? avgConnectMs;
  double? maxConnectMs;
  DateTime? started;
  Duration elapsed = Duration.zero;
  bool _stopRequested = false;
  Future<void>? _run;
  Timer? _ticker;
  var _connects = const ConnectAverage();
  var _samples = <SoakSample>[];
  late List<SoakSample> _samplesView = UnmodifiableListView(_samples);

  /// The finished cycles of the run, oldest first. The Soak test page draws
  /// its graph from them and `SoakCsv` writes them to a file. They stay after
  /// the run ends. [start] replaces the list with an empty one, and
  /// `SoakChartCard` clears its selection when the list is another object.
  /// The list is not capped: a run of a week at one cycle every 4 seconds
  /// adds about 150,000 samples.
  List<SoakSample> get samples => _samplesView;

  Future<void> start() async {
    if (_registrations.registration(_selected.id, Tier.high) == null) {
      _toasts.error('The soak test needs the high tier registration.');
      return;
    }
    await stop();
    await _session.close();
    tests = 0;
    connectionFailures = 0;
    commandFailures = 0;
    minConnectMs = null;
    avgConnectMs = null;
    maxConnectMs = null;
    _connects = const ConnectAverage();
    _samples = [];
    _samplesView = UnmodifiableListView(_samples);
    deviceName = _selected.name ?? '';
    started = DateTime.now();
    elapsed = Duration.zero;
    isRunning = true;
    _stopRequested = false;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    notifyListeners();
    _run = _loop();
  }

  Future<void> stop() async {
    _stopRequested = true;
    _ticker?.cancel();
    _ticker = null;
    await _run;
    _run = null;
    isRunning = false;
    notifyListeners();
  }

  void _tick() {
    final started = this.started;
    if (started != null) {
      elapsed = DateTime.now().difference(started);
      notifyListeners();
    }
  }

  Future<void> _loop() async {
    while (!_stopRequested) {
      final cycleStarted = DateTime.now();
      Duration? connectTime;
      var result = SoakResult.passed;
      try {
        final security = await _registrations.security(_selected.id, Tier.high);
        final peripheral = _scanner.createPeripheral(await _selected.find());
        final secure = SecurePeripheral(peripheral, _options.value, security);
        try {
          final stopwatch = Stopwatch()..start();
          await peripheral.connect();
          connectTime = stopwatch.elapsed;
          _recordConnect(connectTime.inMicroseconds / 1000);
          try {
            await _echo(secure);
          } catch (_) {
            commandFailures++;
            result = SoakResult.commandFailed;
          }
        } catch (_) {
          connectionFailures++;
          result = SoakResult.connectionFailed;
        } finally {
          await secure.close();
        }
      } catch (_) {
        connectionFailures++;
        result = SoakResult.connectionFailed;
      }
      tests++;
      _samples.add(SoakSample(_samples.length + 1, cycleStarted, connectTime, result));
      _tick();
      if (_stopRequested) break;
      final delaySeconds = _options.value.minCycleDelay.inSeconds + _random.nextInt(_options.value.maxCycleDelay.inSeconds - _options.value.minCycleDelay.inSeconds + 1);
      await Future<void>.delayed(Duration(seconds: delaySeconds));
    }
    isRunning = false;
    notifyListeners();
  }

  void _recordConnect(double ms) {
    minConnectMs = minConnectMs == null ? ms : min(minConnectMs!, ms);
    maxConnectMs = maxConnectMs == null ? ms : max(maxConnectMs!, ms);
    _connects = _connects.add(ms);
    avgConnectMs = _connects.averageMs;
  }

  /// Sends MCUmgr's os echo through the cycle's session and compares the
  /// reply with the text sent. The echo carries a CBOR text string, so the
  /// text is printable ASCII, and its 1536 characters span several segments.
  /// The link's held session is the cycle's session, so the link opens no
  /// session of its own.
  Future<void> _echo(SecurePeripheral secure) async {
    final text = String.fromCharCodes(List.generate(1536, (_) => 0x20 + _random.nextInt(0x7f - 0x20)));
    final link = NoiseMcuMgrLink(() => secure, () => throw StateError("The soak cycle's session is closed."));
    try {
      final reply = await McuMgrClient(link).write(McuMgrCommands.groupOs, 0, {'d': text});
      if (reply['r'] != text) {
        throw BleTransportException('The echoed text does not match the text sent.');
      }
    } finally {
      await link.release();
    }
  }
}

/// The connect times of the cycles of a soak run whose connection was made.
/// [SoakLoop] adds a cycle's time when its connection is made and adds
/// nothing for a cycle that failed before it, so [averageMs] is the mean of
/// the connects only. The average is the total divided by the count, rather
/// than an average updated in place, so it does not depend on the order or
/// the number of earlier updates. An instance does not change. [add] returns
/// the next one.
final class ConnectAverage {
  const ConnectAverage([this.count = 0, this.totalMs = 0]);

  final int count;
  final double totalMs;

  ConnectAverage add(double ms) => ConnectAverage(count + 1, totalMs + ms);

  /// The mean connect time in milliseconds, or null before the first connect.
  double? get averageMs => count == 0 ? null : totalMs / count;
}
