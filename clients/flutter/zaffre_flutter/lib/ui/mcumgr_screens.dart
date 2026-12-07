// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/registration_repository.dart';
import '../data/selected_device.dart';
import '../domain/command_runner.dart';
import '../domain/mcumgr_commands.dart';
import '../domain/mcumgr_runner.dart';
import '../domain/soak_loop.dart';
import 'screens.dart';

const _needsRegistration = Text('MCUmgr needs a high privilege registration with the device.', style: TextStyle(fontSize: 12));

/// The MCUmgr page: the commands, under a heading for each group. A tap on a
/// command opens its page. The device is asked which groups it serves when the
/// page opens, and the groups it does not serve are left out.
class McuMgrScreen extends StatefulWidget {
  const McuMgrScreen({super.key});

  @override
  State<McuMgrScreen> createState() => _McuMgrScreenState();
}

class _McuMgrScreenState extends State<McuMgrScreen> {
  @override
  void initState() {
    super.initState();
    // The read notifies listeners, which is not allowed while the page builds.
    final runner = context.read<McuMgrRunner>();
    WidgetsBinding.instance.addPostFrameCallback((_) => runner.readGroups());
  }

  @override
  Widget build(BuildContext context) {
    final runner = context.watch<McuMgrRunner>();
    final selected = context.watch<SelectedDevice>();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const DeviceHeader(),
        if (selected.registered?.high == null) const Padding(padding: EdgeInsets.only(bottom: 8), child: _needsRegistration),
        if (runner.isReadingGroups)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Row(children: [
              SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 12),
              Text('Reading the groups the device serves…'),
            ]),
          ),
        for (final group in runner.groups) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(group.name, key: ValueKey('group-${group.name}'), style: Theme.of(context).textTheme.titleMedium),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (final (index, command) in group.commands.indexed) ...[
                if (index > 0) const Divider(height: 1),
                ListTile(
                  key: ValueKey('command-${command.group}-${command.name}'),
                  title: Text(command.name),
                  subtitle: Text(command.description),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(McuMgrCommandScreen.route(command)),
                ),
              ],
            ]),
          ),
        ],
      ],
    );
  }
}

/// One MCUmgr command: a field for each parameter, the Run button, and what
/// the device returned.
class McuMgrCommandScreen extends StatefulWidget {
  const McuMgrCommandScreen(this.command, {super.key});

  final McuMgrCommand command;

  static Route<void> route(McuMgrCommand command) => MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text('${command.group} ${command.name}', key: const ValueKey('page-title'))),
          body: SafeArea(child: McuMgrCommandScreen(command)),
        ),
      );

  @override
  State<McuMgrCommandScreen> createState() => _McuMgrCommandScreenState();
}

class _McuMgrCommandScreenState extends State<McuMgrCommandScreen> {
  @override
  void initState() {
    super.initState();
    context.read<McuMgrRunner>().open(widget.command);
  }

  @override
  Widget build(BuildContext context) {
    final runner = context.watch<McuMgrRunner>();
    final registered = context.watch<SelectedDevice>().registered?.high != null;
    final busy = context.watch<CommandRunner>().isBusy || context.watch<SoakLoop>().isRunning;
    final loaded = context.watch<RegistrationRepository>().isLoaded;
    final command = widget.command;
    final report = runner.report;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const DeviceHeader(),
        Text(command.description),
        for (final parameter in command.parameters)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextFormField(
              key: ValueKey('input-${parameter.name}'),
              initialValue: runner.inputs[parameter.name],
              decoration: InputDecoration(
                labelText: parameter.isOptional ? '${parameter.name} (optional)' : parameter.name,
                helperText: parameter.description,
                helperMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
              autocorrect: false,
              onChanged: (value) => runner.inputs[parameter.name] = value,
            ),
          ),
        const SizedBox(height: 12),
        Row(children: [
          FilledButton(key: const ValueKey('run'), onPressed: registered && loaded && !busy ? runner.run : null, child: const Text('Run')),
          if (runner.isRunning) const Padding(padding: EdgeInsets.only(left: 12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
        ]),
        if (!registered) const Padding(padding: EdgeInsets.only(top: 8), child: _needsRegistration),
        if (runner.status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(runner.status, key: const ValueKey('status'))),
        if (report != null) Padding(padding: const EdgeInsets.only(top: 12), child: _ReportTable(report)),
      ],
    );
  }
}

/// A report's table. The table scrolls sideways when it is wider than the
/// page.
class _ReportTable extends StatelessWidget {
  const _ReportTable(this.report);

  final McuMgrReport report;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    Widget cell(String text, [TextStyle? style]) => Padding(padding: const EdgeInsets.fromLTRB(0, 4, 16, 4), child: Text(text, style: style));
    return Card(
      key: const ValueKey('table'),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(12),
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: [
            TableRow(children: [for (final column in report.columns!) cell(column, style?.copyWith(fontWeight: FontWeight.bold))]),
            for (final row in report.rows) TableRow(children: [for (final text in row) cell(text, style)]),
          ],
        ),
      ),
    );
  }
}
