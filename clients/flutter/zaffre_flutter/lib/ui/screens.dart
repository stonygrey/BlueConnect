// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/build_info.dart';
import '../data/selected_device.dart';
import '../data/pairing_repository.dart';
import '../domain/command_runner.dart';
import '../domain/soak_loop.dart';
import 'qr_scan_page.dart';
import 'update_card.dart';
import 'view_models.dart';

/// The device selected on the Devices tab, which this tab's commands go to.
/// The line is empty when no device is selected, and keeps its height so
/// that the content below it does not move.
class DeviceHeader extends StatelessWidget {
  const DeviceHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final selected = context.watch<SelectedDevice>();
    final paired = selected.paired != null;
    return Row(children: [
      Text(selected.name ?? ' ', key: const ValueKey('selected-name'), style: Theme.of(context).textTheme.headlineSmall),
      if (selected.id != null) ...[
        const SizedBox(width: 8),
        _Chip(paired ? 'paired' : 'selected', paired ? Colors.green : Colors.blue, const ValueKey('selected-state')),
      ],
    ]);
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, this.color, this.textKey);

  final String text;
  final Color color;
  final Key? textKey;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(12)),
        child: Text(text, key: textKey, style: const TextStyle(fontSize: 12)),
      );
}

/// The Devices tab: the devices that are advertising, each with its name, id,
/// the tiers in which the device has this app's key pinned, and RSSI. A paired device shows as "Verdigris" unless it is in pairing mode.
/// Tapping a row selects the device and opens the Noise tab.
class ScanScreen extends StatelessWidget {
  const ScanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scan = context.watch<ScanViewModel>();
    final selected = context.watch<SelectedDevice>();
    // The repository is watched because a change to the pairings changes the
    // scanner's token keys.
    context.watch<PairingRepository>();
    final theme = Theme.of(context);
    return Stack(children: [
      Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.all(16), child: Text('Select a device', style: Theme.of(context).textTheme.headlineSmall)),
        Expanded(
          child: scan.devices.isEmpty
              ? Center(
                  child: scan.scanFailure != null
                      ? Text(scan.scanFailure!)
                      : const Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 8), Text('Scanning for Verdigris devices…')]),
                )
              : ListView(
                  children: [
                    for (final device in scan.devices)
                      Card(
                        // Sibling keys must differ, so the key carries the id.
                        key: ValueKey('device-row-${device.id}'),
                        child: ListTile(
                          title: Text(device.localName),
                          subtitle: Text(device.id),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (scan.verifies(device, 1)) const Icon(Icons.arrow_upward, color: Colors.green, semanticLabel: 'paired: high'),
                              if (scan.verifies(device, 0)) const Icon(Icons.arrow_downward, color: Colors.green, semanticLabel: 'paired: low'),
                              if (!device.isConnectable) const Text('not connectable', style: TextStyle(color: Colors.orange)),
                              Padding(padding: const EdgeInsets.only(left: 8), child: Text('${device.rssi.valueDbm} dBm')),
                              if (device.id == selected.id) const Icon(Icons.check),
                            ],
                          ),
                          onTap: () => scan.select(device),
                        ),
                      ),
                  ],
                ),
        ),
      ],
      ),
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

/// The Noise tab: the app's pairings with the selected device, one card per
/// tier, High first.
class NoiseScreen extends StatelessWidget {
  const NoiseScreen({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          DeviceHeader(),
          SizedBox(height: 8),
          Text('Noise XX link security; each tier is enabled independently.'),
          Text("Pair: Mutual key pinning, confirmed with the board's button.", style: TextStyle(fontSize: 12)),
          SizedBox(height: 8),
          PairingCard(Tier.high),
          PairingCard(Tier.low),
        ],
      );
}

class PairingCard extends StatelessWidget {
  const PairingCard(this.tier, {super.key});

  final Tier tier;

  @override
  Widget build(BuildContext context) {
    final noise = context.watch<NoiseViewModel>();
    final pairings = context.watch<PairingRepository>();
    final commands = context.watch<CommandRunner>();
    context.watch<SoakLoop>();
    final selected = context.watch<SelectedDevice>();
    final advertising = context.watch<ScanViewModel>().isAdvertising(selected.id);
    if (!pairings.isLoaded) {
      return const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Loading credentials…')));
    }
    final pairing = pairings.pairing(selected.id, tier);
    final canRun = noise.canRun;
    final state = pairing?.origin.label ?? 'Unsecured';
    final result = commands.pairResult(tier);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${tier.title}: $state', key: ValueKey('title-${tier.key}'), style: Theme.of(context).textTheme.titleMedium),
            Text(_status(pairing, advertising), key: ValueKey('status-${tier.key}'), style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            if (pairing != null)
              OutlinedButton(key: ValueKey('unpair-${tier.key}'), onPressed: canRun ? () => noise.unpair(tier) : null, child: const Text('Unpair'))
            else
              Row(children: [
                FilledButton(key: ValueKey('pair-${tier.key}'), onPressed: canRun ? () => noise.pair(tier) : null, child: const Text('Pair')),
                const SizedBox(width: 12),
                Text('Confirm with ${tier.button}', style: const TextStyle(fontSize: 12)),
              ]),
            if (pairing == null) ...[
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
  /// one of the app's pairings. A paired device in the scan list is therefore
  /// one the app can open a session with.
  String _status(TierPairing? pairing, bool advertising) {
    if (pairing == null) return "Not paired (${tier.key}). Pair to run this page's commands";
    if (advertising) return 'Sessions are encrypted.';
    return 'Paired (${tier.key}), but the device is not advertising to this app. It may be out of range, or it may have been reset. Unpair to start over.';
  }
}

/// The Low and High tabs: the serial number and Echo cards. The device enforces
/// the tier, so on Low the serial number commands come back
/// `PERMISSION_DENIED`. A card's bar is blue when this tab's tier may run its
/// commands and red when the device will refuse them.
class CommandsScreen extends StatefulWidget {
  const CommandsScreen(this.tier, {super.key});

  final Tier tier;

  @override
  State<CommandsScreen> createState() => _CommandsScreenState();
}

class _CommandsScreenState extends State<CommandsScreen> {
  late final TextEditingController _serial;
  late final TextEditingController _echo;

  @override
  void initState() {
    super.initState();
    final noise = context.read<NoiseViewModel>();
    _serial = TextEditingController(text: noise.serialInput[widget.tier]);
    _echo = TextEditingController(text: noise.echoInput[widget.tier]);
  }

  @override
  void dispose() {
    _serial.dispose();
    _echo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tier = widget.tier;
    final noise = context.watch<NoiseViewModel>();
    context.watch<CommandRunner>();
    context.watch<SoakLoop>();
    context.watch<SelectedDevice>();
    context.watch<PairingRepository>();
    final canRun = noise.canRun;
    if (_serial.text != noise.serialInput[tier] && !_serialFocused) {
      _serial.text = noise.serialInput[tier]!;
    }
    // final on = commands.ledOn(tier);
    // final ledLabel = switch (on) {
    //   true => 'LED 1 is on. Tap to switch it off',
    //   false => 'LED 1 is off. Tap to switch it on',
    //   null => 'LED 1 state not read yet. Tap to read it',
    // };
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const DeviceHeader(),
        Text(tier.title, style: Theme.of(context).textTheme.titleLarge),
        _CommandCard(
          permitted: tier == Tier.high,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Serial Number', style: Theme.of(context).textTheme.titleMedium),
              TextField(
                key: ValueKey('serial-input-${tier.key}'),
                controller: _serial,
                decoration: const InputDecoration(labelText: 'Serial number'),
                keyboardType: TextInputType.number,
                onChanged: (value) => noise.serialInput[tier] = value,
              ),
              const SizedBox(height: 8),
              Row(children: [
                OutlinedButton(key: ValueKey('serial-read-${tier.key}'), onPressed: canRun ? () => noise.readSerial(tier) : null, child: const Text('Read')),
                const SizedBox(width: 8),
                OutlinedButton(key: ValueKey('serial-write-${tier.key}'), onPressed: canRun ? () => noise.writeSerial(tier) : null, child: const Text('Write')),
              ]),
            ]),
          ),
        ),
        // The LED card is switched off for now. The LED commands and their
        // state in the models are kept.
        // Card(
        //   child: Padding(
        //     padding: const EdgeInsets.all(16),
        //     child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        //       Text('LED 1', style: Theme.of(context).textTheme.titleMedium),
        //       Row(children: [
        //         InkWell(
        //           key: ValueKey('led-${tier.key}'),
        //           onTap: canRun ? () => noise.tapLed(tier) : null,
        //           customBorder: const CircleBorder(),
        //           child: Container(
        //             width: 44,
        //             height: 44,
        //             decoration: BoxDecoration(
        //               shape: BoxShape.circle,
        //               color: switch (on) { true => Colors.amber, false => Colors.grey, null => Theme.of(context).colorScheme.outline },
        //             ),
        //             child: on == null ? const Icon(Icons.refresh, color: Colors.white) : null,
        //           ),
        //         ),
        //         const SizedBox(width: 12),
        //         Expanded(child: Text(ledLabel, key: ValueKey('led-label-${tier.key}'), style: const TextStyle(fontSize: 12))),
        //         IconButton(key: ValueKey('led-read-${tier.key}'), onPressed: canRun ? () => noise.readLed(tier) : null, icon: const Icon(Icons.refresh), tooltip: 'Read LED state'),
        //       ]),
        //     ]),
        //   ),
        // ),
        _CommandCard(
          permitted: true,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Echo', style: Theme.of(context).textTheme.titleMedium),
              TextField(
                key: ValueKey('echo-input-${tier.key}'),
                controller: _echo,
                decoration: const InputDecoration(labelText: 'Payload'),
                onChanged: (value) => noise.echoInput[tier] = value,
              ),
              const SizedBox(height: 8),
              OutlinedButton(key: ValueKey('echo-write-${tier.key}'), onPressed: canRun ? () => noise.echo(tier) : null, child: const Text('Write')),
            ]),
          ),
        ),
      ],
    );
  }

  bool get _serialFocused => FocusManager.instance.primaryFocus?.context?.widget is EditableText;
}

/// A card with a 4-pixel bar down its left edge. The bar is blue when the
/// tab's tier may run the card's commands and red when the device will
/// refuse them.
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

/// The Tools tab: the firmware update card, and below it the soak loop with
/// its counters.
class ToolsScreen extends StatelessWidget {
  const ToolsScreen({super.key});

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
        const UpdateCard(),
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
              const Text('Each cycle connects, echoes, and disconnects. It uses the high-tier pairing, or the low-tier pairing when that is the only one.', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 8),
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
