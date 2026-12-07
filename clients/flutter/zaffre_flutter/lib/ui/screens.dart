// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/build_info.dart';
import '../data/selected_device.dart';
import '../data/registration_repository.dart';
import '../domain/command_runner.dart';
import '../domain/device_models.dart';
import '../domain/device_session.dart';
import '../domain/soak_loop.dart';
import 'advertisement_screens.dart';
import 'link_log_card.dart';
import 'mcumgr_screens.dart';
import 'qr_scan_page.dart';
import 'rssi_card.dart';
import 'soak_chart_card.dart';
import 'update_card.dart';
import 'view_models.dart';

/// The device selected in the device list, which this page's commands go to.
/// The line is empty when no device is selected, and keeps its height so
/// that the content below it does not move.
class DeviceHeader extends StatelessWidget {
  const DeviceHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final selected = context.watch<SelectedDevice>();
    final registered = selected.registered;
    return Row(children: [
      Text(selected.name ?? ' ', key: const ValueKey('selected-name'), style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(width: 8),
      // The same icons as the device list: an arrow for each tier the app
      // holds a registration in.
      if (registered?.high != null) const Icon(Icons.arrow_upward, color: Colors.green, semanticLabel: 'registered: high'),
      if (registered?.low != null) const Icon(Icons.arrow_downward, color: Colors.green, semanticLabel: 'registered: low'),
    ]);
  }
}

/// The device list: the devices that are advertising, each with its name, id,
/// the tiers in which the device has this app's key pinned, and RSSI. A registered device shows as the bare device name unless it is in registration mode.
/// Tapping a row selects the device and opens its page. The chevron button at
/// the end of a row expands the row to show the device's decoded
/// advertisement. Selection and expansion are separate: any number of rows
/// can be expanded, and expanding a row does not select its device.
///
/// The signal strength card is above the list while the list has a device.
/// It stays in place while the list scrolls, so the line of a device far down
/// the list can be seen when its marker is tapped. On a screen less than
/// [_pinnedFrom] high the card would leave no room for the rows, so there it
/// is the first item of the list and scrolls with it.
class ScanScreen extends StatelessWidget {
  const ScanScreen({super.key});

  static const _pinnedFrom = 500.0;

  @override
  Widget build(BuildContext context) {
    final scan = context.watch<ScanViewModel>();
    final selected = context.watch<SelectedDevice>();
    // The repository is watched because a change to the registrations changes the
    // scanner's token keys. It also gives a registered device's recorded name.
    final registrations = context.watch<RegistrationRepository>();
    final theme = Theme.of(context);
    String title(Advertisement device) => DeviceModels.title(device.localName, device.model, registrations.device(device.id)?.name);
    return Stack(children: [
      LayoutBuilder(builder: (context, constraints) {
        final pinned = constraints.maxHeight >= _pinnedFrom;
        final card = RssiCard(history: scan.history, colours: scan.colours);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pinned && scan.devices.isNotEmpty) card,
            Expanded(
              child: scan.devices.isEmpty
                  ? Center(
                      child: scan.scanFailure != null
                          ? Text(scan.scanFailure!)
                          : const Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 8), Text('Scanning for ${ProductConstants.deviceName} devices…')]),
                    )
                  : ListView(
                      children: [
                        if (!pinned) card,
                        for (final device in scan.devices)
                          Card(
                            // Sibling keys must differ, so the key carries the id.
                            key: ValueKey('device-row-${device.id}'),
                            child: _DeviceRow(
                              device: device,
                              title: title(device),
                              isSelected: device.id == selected.id,
                              onTap: () {
                                scan.select(device);
                                Navigator.of(context).push(DeviceScreen.route());
                              },
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        );
      }),
      Positioned(
        left: 12,
        bottom: 6,
        child: IgnorePointer(
          child: FutureBuilder<String>(
            future: BuildInfo.label,
            builder: (context, snapshot) => Text(
              snapshot.data ?? '',
              key: const ValueKey('build-label'),
              style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// One row of the device list, an [Expansible] whose header is a [ListTile]
/// and whose body is the [AdvertisementSummary]. The tile's [onTap] selects
/// the device. The chevron [IconButton] at the end of the tile expands and
/// collapses the row through the [ExpansibleController] that
/// [ScanViewModel.expansion] keeps for the device id. [ExpansionTile] is not
/// used, because a tap on its title expands it, and here a tap on the title
/// selects the device.
class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.device, required this.title, required this.isSelected, required this.onTap});

  final Advertisement device;
  final String title;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scan = context.watch<ScanViewModel>();
    final controller = scan.expansion(device.id);
    return Expansible(
      controller: controller,
      headerBuilder: (context, animation) => ListTile(
        // The marker's and the chevron's tap targets are 48 pixels wide, so
        // the padding and the gaps around them are 4.
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        horizontalTitleGap: 4,
        leading: RssiMarker(
          key: ValueKey('rssi-marker-${device.id}'),
          slot: scan.colours.slotOf(device.id),
          title: title,
          onToggle: () => scan.toggleColour(device.id),
        ),
        title: Text(title),
        // A row whose title does not have the kit's name shows it before the id.
        subtitle: Row(children: [
          Flexible(
            child: Text(
              [if (title == device.localName) ?DeviceModels.name(device.model), device.id].join(', '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (scan.verifies(device, 1)) const Icon(Icons.arrow_upward, size: 18, color: Colors.green, semanticLabel: 'registered: high'),
          if (scan.verifies(device, 0)) const Icon(Icons.arrow_downward, size: 18, color: Colors.green, semanticLabel: 'registered: low'),
          if (!device.isConnectable) const Padding(padding: EdgeInsets.only(left: 6), child: Text('not connectable', style: TextStyle(color: Colors.orange))),
          Padding(padding: const EdgeInsets.only(left: 6), child: Text('${device.rssi.valueDbm} dBm')),
        ]),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isSelected) const Icon(Icons.check, semanticLabel: 'selected'),
            IconButton(
              key: ValueKey('adv-toggle-${device.id}'),
              onPressed: () => controller.isExpanded ? controller.collapse() : controller.expand(),
              // The button merges its icon's semantics, so the label and the
              // expanded state are those of the button.
              icon: Semantics(
                label: 'Show advertisement',
                expanded: controller.isExpanded,
                child: RotationTransition(turns: animation.drive(Tween(begin: 0.0, end: 0.5)), child: const Icon(Icons.expand_more)),
              ),
            ),
          ],
        ),
        onTap: onTap,
      ),
      bodyBuilder: (context, animation) => AdvertisementSummary(device),
    );
  }
}

/// A page above the device list: a bar with the page's title and a Back
/// button, and the page's content below it.
class _Page extends StatelessWidget {
  const _Page(this.title, this.child);

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title, key: const ValueKey('page-title'))),
        body: SafeArea(child: child),
      );
}

Route<void> _route(String title, Widget child) => MaterialPageRoute(builder: (_) => _Page(title, child));

/// The selected device's page: one row for each section, and the link log
/// card under them. A tap on a row opens the section's page.
class DeviceScreen extends StatelessWidget {
  const DeviceScreen({super.key});

  static Route<void> route() => _route('Device', const DeviceScreen());

  @override
  Widget build(BuildContext context) {
    Widget row(String key, String title, String description, Widget page) => ListTile(
          key: ValueKey('section-$key'),
          title: Text(title),
          subtitle: Text(description),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(_route(title, page)),
        );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const DeviceHeader(),
        const SizedBox(height: 8),
        const ConnectionRow(),
        const SizedBox(height: 8),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            row('security', 'Security', 'Register or provision each privilege tier.', const SecurityScreen()),
            const Divider(height: 1),
            row('commands', 'Commands', 'Run the temperature and advertising interval commands at either tier.', const CommandsScreen()),
            const Divider(height: 1),
            row('firmware', 'Firmware', 'Update the device\'s firmware.', const FirmwareScreen()),
            const Divider(height: 1),
            row('mcumgr', 'MCUmgr', 'Run MCUmgr commands on the device.', const McuMgrScreen()),
            const Divider(height: 1),
            row('soak', 'Soak test', 'Connect, send an MCUmgr echo, and disconnect, repeatedly.', const SoakScreen()),
          ]),
        ),
        const SizedBox(height: 8),
        const LinkLogCard(),
      ],
    );
  }
}

/// The Connect or Disconnect button on a device's page, and a line that says
/// what commands do in the present state.
class ConnectionRow extends StatelessWidget {
  const ConnectionRow({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<DeviceSession>();
    final commands = context.watch<CommandRunner>();
    final loop = context.watch<SoakLoop>();
    final selected = context.watch<SelectedDevice>();
    final open = session.peripheral(selected.id) != null;
    final canConnect = selected.registered != null && !commands.isBusy && !loop.isRunning;
    return Row(children: [
      if (open)
        OutlinedButton(key: const ValueKey('disconnect'), onPressed: commands.isBusy ? null : commands.disconnect, child: const Text('Disconnect'))
      else
        FilledButton(key: const ValueKey('connect'), onPressed: canConnect ? commands.connect : null, child: const Text('Connect')),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          open ? 'Connected, ${session.tier?.key} privilege. Commands use this session.' : 'Not connected. Each command connects for itself.',
          key: const ValueKey('connection'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ]);
  }
}

/// The Security page: the app's registrations with the selected device, one card
/// per tier, High first.
class SecurityScreen extends StatelessWidget {
  const SecurityScreen({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          DeviceHeader(),
          SizedBox(height: 8),
          Text('Noise XX link security; each tier is enabled independently.'),
          Text("Register: Mutual key pinning, confirmed with the board's button.", style: TextStyle(fontSize: 12)),
          SizedBox(height: 8),
          RegistrationCard(Tier.high),
          RegistrationCard(Tier.low),
        ],
      );
}

class RegistrationCard extends StatelessWidget {
  const RegistrationCard(this.tier, {super.key});

  final Tier tier;

  @override
  Widget build(BuildContext context) {
    final noise = context.watch<NoiseViewModel>();
    final registrations = context.watch<RegistrationRepository>();
    final commands = context.watch<CommandRunner>();
    context.watch<SoakLoop>();
    final selected = context.watch<SelectedDevice>();
    final advertising = context.watch<ScanViewModel>().isAdvertising(selected.id);
    if (!registrations.isLoaded) {
      return const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Loading credentials…')));
    }
    final registration = registrations.registration(selected.id, tier);
    final canRun = noise.canRun;
    final state = registration?.origin.label ?? 'Unsecured';
    final result = commands.registerResult(tier);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${tier.title}: $state', key: ValueKey('title-${tier.key}'), style: Theme.of(context).textTheme.titleMedium),
            Text(_status(registration, advertising), key: ValueKey('status-${tier.key}'), style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            if (registration != null)
              OutlinedButton(key: ValueKey('unregister-${tier.key}'), onPressed: canRun ? () => noise.unregister(tier) : null, child: const Text('Unregister'))
            else
              Row(children: [
                FilledButton(key: ValueKey('register-${tier.key}'), onPressed: canRun ? () => noise.register(tier) : null, child: const Text('Register')),
                const SizedBox(width: 12),
                Text('Confirm with ${DeviceModels.confirmButton(tier)}', key: ValueKey('confirm-${tier.key}'), style: const TextStyle(fontSize: 12)),
              ]),
            if (registration == null) ...[
              const Divider(),
              Row(children: [
                OutlinedButton.icon(
                  key: ValueKey('scan-${tier.key}'),
                  onPressed: noise.canScan
                      ? () async {
                          final text = await Navigator.of(context).push(MaterialPageRoute<String>(builder: (_) => const QrScanPage()));
                          if (text != null) await noise.provision(tier, text);
                        }
                      : null,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scan QR'),
                ),
                const SizedBox(width: 12),
                const Expanded(child: Text('Provision from the QR created over USB, or an enrollment card.', style: TextStyle(fontSize: 12))),
              ]),
            ],
            if (result.isNotEmpty) Text(result, key: ValueKey('result-${tier.key}'), style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }

  /// The scanner lists a device under its device id only when its tokens match
  /// one of the app's registrations. A registered device in the scan list is therefore
  /// one the app can open a session with.
  String _status(TierRegistration? registration, bool advertising) {
    if (registration == null) return "Not registered (${tier.key}). Register to run this page's commands";
    if (advertising) return 'Sessions are encrypted.';
    return 'Registered (${tier.key}), but the device is not advertising to this app. It may be out of range, or it may have been reset. Unregister to start over.';
  }
}

/// The Commands page: a High or Low choice, and the tier's Temperature and
/// Advertising interval cards below it.
class CommandsScreen extends StatefulWidget {
  const CommandsScreen({super.key});

  @override
  State<CommandsScreen> createState() => _CommandsScreenState();
}

class _CommandsScreenState extends State<CommandsScreen> {
  Tier _tier = Tier.high;

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: SegmentedButton<Tier>(
            segments: const [
              ButtonSegment(value: Tier.high, label: Text('High', key: ValueKey('tier-high'))),
              ButtonSegment(value: Tier.low, label: Text('Low', key: ValueKey('tier-low'))),
            ],
            selected: {_tier},
            showSelectedIcon: false,
            onSelectionChanged: (selection) => setState(() => _tier = selection.first),
          ),
        ),
        // The key gives each tier its own state, which holds the text fields.
        Expanded(child: TierCommands(_tier, key: ValueKey('commands-${_tier.key}'))),
      ]);
}

/// One tier's Temperature and Advertising interval cards. The device enforces
/// the tier, so on Low the advertising interval commands come back
/// `PERMISSION_DENIED`. A card's bar is blue when the tier may run its
/// commands and red when the device will refuse them.
class TierCommands extends StatefulWidget {
  const TierCommands(this.tier, {super.key});

  final Tier tier;

  @override
  State<TierCommands> createState() => _TierCommandsState();
}

class _TierCommandsState extends State<TierCommands> {
  late final TextEditingController _interval;

  @override
  void initState() {
    super.initState();
    final noise = context.read<NoiseViewModel>();
    _interval = TextEditingController(text: noise.intervalInput[widget.tier]);
  }

  @override
  void dispose() {
    _interval.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tier = widget.tier;
    final noise = context.watch<NoiseViewModel>();
    context.watch<CommandRunner>();
    context.watch<SoakLoop>();
    context.watch<SelectedDevice>();
    context.watch<RegistrationRepository>();
    final canRun = noise.canRun;
    // A Read or a Write changes the view model's text. The field takes it
    // unless the user is typing in a field.
    if (_interval.text != noise.intervalInput[tier] && !_fieldFocused) {
      _interval.text = noise.intervalInput[tier]!;
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const DeviceHeader(),
        _CommandCard(
          permitted: true,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Expanded(child: Text('Temperature', style: Theme.of(context).textTheme.titleMedium)),
              OutlinedButton(key: ValueKey('temperature-read-${tier.key}'), onPressed: canRun ? () => noise.readTemperature(tier) : null, child: const Text('Read')),
            ]),
          ),
        ),
        _CommandCard(
          permitted: tier == Tier.high,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Advertising interval', style: Theme.of(context).textTheme.titleMedium),
              TextField(
                key: ValueKey('interval-input-${tier.key}'),
                controller: _interval,
                decoration: const InputDecoration(labelText: 'Milliseconds'),
                keyboardType: TextInputType.number,
                onChanged: (value) => noise.intervalInput[tier] = value,
              ),
              const SizedBox(height: 8),
              Row(children: [
                OutlinedButton(key: ValueKey('interval-read-${tier.key}'), onPressed: canRun ? () => noise.readInterval(tier) : null, child: const Text('Read')),
                const SizedBox(width: 8),
                OutlinedButton(key: ValueKey('interval-write-${tier.key}'), onPressed: canRun ? () => noise.writeInterval(tier) : null, child: const Text('Write')),
              ]),
            ]),
          ),
        ),
      ],
    );
  }

  bool get _fieldFocused => FocusManager.instance.primaryFocus?.context?.widget is EditableText;
}

/// A card with a 4-pixel bar down its left edge. The bar is blue when the
/// tier may run the card's commands and red when the device will refuse
/// them.
class _CommandCard extends StatelessWidget {
  const _CommandCard({required this.permitted, required this.child});

  final bool permitted;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(width: 4, color: permitted ? const Color(0xFF0014A8) : const Color(0xFFC62828))),
        ),
        child: child,
      ),
    );
  }
}

/// The Firmware page: the firmware update card.
class FirmwareScreen extends StatelessWidget {
  const FirmwareScreen({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(16),
        children: const [DeviceHeader(), UpdateCard()],
      );
}

/// The Soak test page: the Start and Stop buttons, the Connect time card with
/// the graph of the run, and the soak loop's counters.
class SoakScreen extends StatelessWidget {
  const SoakScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<LoopViewModel>();
    final loop = context.watch<SoakLoop>();
    final selected = context.watch<SelectedDevice>();
    final started = loop.started != null;
    String ms(double? value) => value == null ? '—' : '${value.toStringAsFixed(0)} ms';
    String two(int v) => v.toString().padLeft(2, '0');
    final elapsed = loop.elapsed.inSeconds;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const DeviceHeader(),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(loop.isRunning ? 'Connection soak test (running)' : 'Connection soak test', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Row(children: [
                FilledButton(key: const ValueKey('loop-start'), onPressed: !loop.isRunning && selected.id != null ? vm.start : null, child: const Text('Start')),
                const SizedBox(width: 8),
                OutlinedButton(key: const ValueKey('loop-stop'), onPressed: loop.isRunning ? vm.stop : null, child: const Text('Stop')),
              ]),
              const SizedBox(height: 8),
              const Text('Each cycle connects, sends an MCUmgr echo, and disconnects. It needs the high-tier registration.', style: TextStyle(fontSize: 12)),
            ]),
          ),
        ),
        SoakChartCard(samples: loop.samples, started: loop.started, deviceName: loop.deviceName),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _StatRow('Device', loop.deviceName.isEmpty ? '—' : loop.deviceName, 'loop-device'),
              _StatRow('Tests', started ? '${loop.tests}' : '—', 'loop-tests'),
              _StatRow('Connection failures', started ? '${loop.connectionFailures}' : '—', 'loop-connection-failures'),
              _StatRow('Command failures', started ? '${loop.commandFailures}' : '—', 'loop-command-failures'),
              _StatRow('Min connect', ms(loop.minConnectMs), 'loop-min'),
              _StatRow('Average connect', ms(loop.avgConnectMs), 'loop-avg'),
              _StatRow('Max connect', ms(loop.maxConnectMs), 'loop-max'),
              _StatRow('Elapsed', started ? '${two(elapsed ~/ 3600)}:${two(elapsed % 3600 ~/ 60)}:${two(elapsed % 60)}' : '—', 'loop-elapsed'),
            ]),
          ),
        ),
      ],
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow(this.label, this.value, this.tag);

  final String label;
  final String value;
  final String tag;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: Text(label)),
        Text(value, key: ValueKey(tag), style: const TextStyle(fontFamily: 'monospace')),
      ]);
}
