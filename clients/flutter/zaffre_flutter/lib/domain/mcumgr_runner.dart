// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:flutter/foundation.dart';

import '../data/selected_device.dart';
import 'command_runner.dart';
import 'firmware_update.dart';
import 'mcumgr_client.dart';
import 'mcumgr_commands.dart';
import 'mcumgr_sessions.dart';
import 'toasts.dart';

/// The commands of one MCUmgr group, under the group's name.
final class McuMgrCommandGroup {
  const McuMgrCommandGroup(this.name, this.commands);

  final String name;
  final List<McuMgrCommand> commands;
}

/// Runs MCUmgr commands against the selected device, one at a time. Each run
/// opens a high privilege session, sends the command's requests, and closes
/// the session.
final class McuMgrRunner extends ChangeNotifier {
  McuMgrRunner(this._sessions, this._commands, this._selected, this._update, this._toasts) {
    _update.addListener(_updateChanged);
  }

  final McuMgrSessions _sessions;
  final CommandRunner _commands;
  final SelectedDevice _selected;
  final FirmwareUpdate _update;
  final Toasts _toasts;

  /// The groups each device listed, by device id. A null value is a device
  /// with no enumeration group.
  final Map<String, List<int>?> _served = {};
  bool _updateWasRunning = false;

  bool isReadingGroups = false;

  /// The open command; null before a command page has opened.
  McuMgrCommand? command;
  final Map<String, String> inputs = {};
  bool isRunning = false;

  /// The line under the Run button: a command's text result, or the failure.
  String status = '';

  /// The table a command returned; null when it returned text or failed.
  McuMgrReport? report;

  /// The commands to list for the selected device, by group. A device that
  /// has listed its groups shows only the commands of those groups. Every
  /// command is shown before the list is read, and for a device that has no
  /// enumeration group.
  List<McuMgrCommandGroup> get groups {
    final served = _served[_selected.id];
    final groups = <String, List<McuMgrCommand>>{};
    for (final command in McuMgrCommands.all) {
      if (served == null || served.contains(command.groupId)) groups.putIfAbsent(command.group, () => []).add(command);
    }
    return [for (final MapEntry(:key, :value) in groups.entries) McuMgrCommandGroup(key, value)];
  }

  /// Asks the selected device which groups it serves, unless it has already
  /// answered. A failure leaves every command listed.
  Future<void> readGroups() async {
    final id = _selected.id;
    if (id == null || _selected.registered?.high == null || _served.containsKey(id)) return;
    await _commands.exclusive(() async {
      isReadingGroups = true;
      notifyListeners();
      final link = _sessions.link();
      try {
        _served[id] = await McuMgrCommands.servedGroups(McuMgrClient(link));
      } finally {
        await link.release();
        isReadingGroups = false;
        notifyListeners();
      }
    });
  }

  /// Makes [value] the open command, with empty inputs and no result.
  void open(McuMgrCommand value) {
    if (identical(command, value)) return;
    command = value;
    inputs.clear();
    status = '';
    report = null;
  }

  /// Runs the open command with [inputs]. An optional input left empty is not
  /// passed to the command.
  Future<void> run() async {
    final command = this.command;
    if (command == null) return;
    final arguments = <String, String>{};
    for (final parameter in command.parameters) {
      final value = inputs[parameter.name]?.trim() ?? '';
      if (value.isNotEmpty) {
        arguments[parameter.name] = value;
      } else if (!parameter.isOptional) {
        status = 'Enter the ${parameter.name}.';
        report = null;
        notifyListeners();
        return;
      }
    }
    await _commands.exclusive(() async {
      isRunning = true;
      status = '';
      report = null;
      notifyListeners();
      final link = _sessions.link();
      try {
        final result = await command.run(McuMgrClient(link), arguments);
        status = result.text ?? '';
        report = result.columns == null ? null : result;
      } on McuMgrException catch (e) {
        // The page keeps the failure as its status. It is also shown as a
        // toast, as every failure of the device is.
        status = McuMgrCommands.describe(e);
        _toasts.error(status);
      } on FormatException catch (e) {
        // A value the user typed is not valid, and nothing was sent.
        status = e.message;
      } catch (e) {
        status = describe(e);
        _toasts.error(status);
      } finally {
        await link.release();
        isRunning = false;
        notifyListeners();
      }
    });
  }

  /// New firmware may serve different groups, so the lists are dropped when
  /// an update ends.
  void _updateChanged() {
    if (_updateWasRunning && !_update.isRunning) _served.clear();
    _updateWasRunning = _update.isRunning;
  }

  @override
  void dispose() {
    _update.removeListener(_updateChanged);
    super.dispose();
  }
}
