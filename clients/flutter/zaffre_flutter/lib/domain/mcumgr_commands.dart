// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'mcumgr_client.dart';

/// One value a command takes. The command page shows a field for it.
final class McuMgrParameter {
  const McuMgrParameter(this.name, this.description, {this.isOptional = false});

  final String name;
  final String description;
  final bool isOptional;
}

/// What a command returned: a line of text or a table.
final class McuMgrReport {
  const McuMgrReport.text(String this.text)
      : columns = null,
        rows = const [];
  const McuMgrReport.table(List<String> this.columns, this.rows) : text = null;

  final String? text;
  final List<String>? columns;
  final List<List<String>> rows;
}

/// One MCUmgr command a user can run against the device. [groupId] is the
/// MCUmgr group number, which is compared with the groups the device lists.
final class McuMgrCommand {
  const McuMgrCommand(this.groupId, this.group, this.name, this.description, this.run, [this.parameters = const []]);

  final int groupId;
  final String group;
  final String name;
  final String description;
  final List<McuMgrParameter> parameters;
  final Future<McuMgrReport> Function(McuMgrClient client, Map<String, String> arguments) run;
}

/// The MCUmgr commands the app can run: the OS and image groups, and the list
/// of groups from the enumeration group. The firmware serves no other group.
///
/// The command numbers and the names in each request and reply are those of
/// Zephyr's handlers in `subsys/mgmt/mcumgr/grp`.
abstract final class McuMgrCommands {
  static const groupOs = 0;
  static const groupImage = 1;
  static const groupEnumeration = 10;

  static const _hash = McuMgrParameter('hash', 'The image\'s hash in hexadecimal, as the image list prints it.');

  static final List<McuMgrCommand> all = [
    McuMgrCommand(groupOs, 'os', 'echo', 'Sends text and shows what the device returns.', (c, a) async {
      return McuMgrReport.text(_text((await c.write(groupOs, 0, {'d': a['text']}))['r']));
    }, const [McuMgrParameter('text', 'The text to send.')]),
    McuMgrCommand(groupOs, 'os', 'info', 'Shows the kernel, the board, the bootloader, and the MCUmgr buffers.', (c, _) => _information(c)),
    McuMgrCommand(groupOs, 'os', 'tasks', 'Lists the device\'s threads.', (c, _) async {
      final tasks = (await c.read(groupOs, 2))['tasks'];
      return McuMgrReport.table(const ['Thread', 'Priority', 'State', 'Stack used', 'Stack size'], [
        for (final MapEntry(:key, :value) in _entries(tasks))
          [_text(key), _text(value['prio']), _text(value['state']), _text(value['stkuse']), _text(value['stksiz'])],
      ]);
    }),
    McuMgrCommand(groupOs, 'os', 'memory', 'Lists the device\'s heaps.', (c, _) async {
      // Zephyr returns the heaps in a map named "tasks". Each heap is named
      // by its index. The block size is 1 byte, and Zephyr leaves it out
      // unless it was built to send it.
      final heaps = (await c.read(groupOs, 3))['tasks'];
      return McuMgrReport.table(const ['Heap', 'Bytes', 'Free', 'Least free'], [
        for (final MapEntry(:key, :value) in _entries(heaps))
          [
            _text(key),
            for (final field in const ['nblks', 'nfree', 'min'])
              switch (value[field]) { final int blocks => '${blocks * (value['blksiz'] as int? ?? 1)}', _ => '' },
          ],
      ]);
    }),
    McuMgrCommand(groupOs, 'os', 'time', 'Shows the device\'s date and time.', (c, _) async {
      return McuMgrReport.text(_text((await c.read(groupOs, 4))['datetime']));
    }),
    McuMgrCommand(groupOs, 'os', 'set-time', 'Sets the device\'s date and time to this phone\'s.', (c, _) async {
      // Zephyr reads the local date and time, and has no field for a zone.
      await c.write(groupOs, 4, {'datetime': DateTime.now().toIso8601String().substring(0, 19)});
      return const McuMgrReport.text('The time is set.');
    }),
    McuMgrCommand(groupOs, 'os', 'reset', 'Resets the device.', (c, _) async {
      await c.write(groupOs, 5);
      return const McuMgrReport.text('The device acknowledged the reset.');
    }),
    McuMgrCommand(groupImage, 'image', 'list', 'Lists the images in the device\'s slots.', (c, _) async => _slots(await c.read(groupImage, 0))),
    McuMgrCommand(groupImage, 'image', 'test', 'Marks an image to be started once, on trial, at the next reset.', (c, a) async {
      return _slots(await c.write(groupImage, 0, {'hash': _bytes(a['hash']!), 'confirm': false}));
    }, const [_hash]),
    McuMgrCommand(groupImage, 'image', 'confirm', 'Confirms an image, so that MCUboot keeps it. With no hash, the running image is confirmed.', (c, a) async {
      final hash = a['hash'];
      return _slots(await c.write(groupImage, 0, {if (hash != null) 'hash': _bytes(hash), 'confirm': true}));
    }, [McuMgrParameter(_hash.name, _hash.description, isOptional: true)]),
    McuMgrCommand(groupImage, 'image', 'erase', 'Erases the slot an upload goes to.', (c, _) async {
      await c.write(groupImage, 5);
      return const McuMgrReport.text('The slot is erased.');
    }),
    McuMgrCommand(groupImage, 'image', 'slots', 'Shows the size of each slot.', (c, _) async {
      final images = (await c.read(groupImage, 6))['images'];
      return McuMgrReport.table(const ['Image', 'Slot', 'Bytes'], [
        for (final image in _maps(images))
          for (final slot in _maps(image['slots'])) [_text(image['image']), _text(slot['slot']), _text(slot['size'])],
      ]);
    }),
    McuMgrCommand(groupEnumeration, 'device', 'groups', 'Lists the command groups the device has.', (c, _) async {
      return McuMgrReport.table(const ['Group', 'Name'], [for (final id in await _groups(c)) ['$id', _groupName(id)]]);
    }),
  ];

  /// The numbers of the groups the device serves, or null when the device
  /// has no enumeration group to ask.
  static Future<List<int>?> servedGroups(McuMgrClient client) async {
    try {
      return await _groups(client);
    } on McuMgrException catch (e) {
      if (e.group == null && e.code == _notSupported) return null;
      rethrow;
    }
  }

  static const _notSupported = 8;

  /// The sentence shown for an error the device returned. MCUmgr's general
  /// codes are the values of `enum mcumgr_err_t` in Zephyr's
  /// `mgmt/mcumgr/mgmt/mgmt_defines.h`.
  static String describe(McuMgrException error) {
    final group = error.group;
    if (group != null) return 'The device\'s ${_groupName(group)} group returned its error ${error.code}.';
    return switch (error.code) {
      1 => 'The device reported an error and gave no reason.',
      2 => 'The device does not have the memory to run this command.',
      3 => 'The device refused a value that was sent to it.',
      4 => 'The device gave up waiting while it ran this command.',
      5 => 'The device has nothing with that name.',
      6 => 'The device is not in a state to run this command.',
      7 => 'The reply does not fit in the device\'s MCUmgr buffer.',
      _notSupported => 'The device\'s firmware does not serve this command.',
      9 => 'The device received a request that was damaged.',
      10 => 'The device is busy with another request.',
      11 => 'The device refused access.',
      12 => 'The device\'s MCUmgr protocol is older than this app\'s.',
      13 => 'The device\'s MCUmgr protocol is newer than this app\'s.',
      _ => 'The device returned MCUmgr error ${error.code}.',
    };
  }

  static Future<McuMgrReport> _information(McuMgrClient client) async {
    final rows = [
      ['System', _text((await client.read(groupOs, 7, {'format': 'a'}))['output'])],
    ];
    // A device may have been built without either of these commands.
    try {
      final name = (await client.read(groupOs, 8))['bootloader'];
      final mode = await client.read(groupOs, 8, {'query': 'mode'});
      rows.add(['Bootloader', '${_text(name)}, mode ${_text(mode['mode'])}, downgrade prevention ${mode['no-downgrade'] == true ? 'on' : 'off'}']);
    } on McuMgrException {
      // The row is left out.
    }
    try {
      final parameters = await client.read(groupOs, 6);
      rows.add(['MCUmgr buffers', '${_text(parameters['buf_count'])} of ${_text(parameters['buf_size'])} bytes']);
    } on McuMgrException {
      // The row is left out.
    }
    return McuMgrReport.table(const ['Item', 'Value'], rows);
  }

  static McuMgrReport _slots(Map<Object?, Object?> reply) => McuMgrReport.table(const ['Image', 'Slot', 'Version', 'State', 'Hash'], [
        for (final slot in _maps(reply['images']))
          [
            // Zephyr leaves the image number out when the device has one image.
            _text(slot['image'] ?? 0),
            _text(slot['slot']),
            _text(slot['version']),
            [
              if (slot['active'] == true) 'running',
              if (slot['confirmed'] == true) 'confirmed',
              if (slot['pending'] == true) 'pending',
              if (slot['permanent'] == true) 'permanent',
            ].join(', '),
            switch (slot['hash']) { final List<int> hash => hash.map((b) => b.toRadixString(16).padLeft(2, '0')).join(), _ => '' },
          ],
      ]);

  /// The enumeration group's list command, which returns the number of every
  /// group the device serves.
  static Future<List<int>> _groups(McuMgrClient client) async =>
      switch ((await client.read(groupEnumeration, 1))['groups']) { final List<Object?> groups => groups.whereType<int>().toList(), _ => const [] };

  static String _groupName(int id) => switch (id) {
        0 => 'os',
        1 => 'image',
        2 => 'stat',
        3 => 'settings',
        8 => 'fs',
        9 => 'shell',
        groupEnumeration => 'enumeration',
        63 => 'zephyr',
        _ => 'group $id',
      };

  static String _text(Object? value) => value?.toString() ?? '';

  static Iterable<Map<Object?, Object?>> _maps(Object? value) => value is List ? value.whereType<Map<Object?, Object?>>() : const [];

  static Iterable<MapEntry<Object?, Map<Object?, Object?>>> _entries(Object? value) sync* {
    if (value is! Map) return;
    for (final entry in value.entries) {
      if (entry.value case final Map<Object?, Object?> fields) yield MapEntry(entry.key, fields);
    }
  }

  static Uint8List _bytes(String hex) {
    final digits = hex.replaceAll(' ', '');
    if (digits.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(digits)) throw const FormatException('The hash is not hexadecimal.');
    return Uint8List.fromList([for (var i = 0; i < digits.length; i += 2) int.parse(digits.substring(i, i + 2), radix: 16)]);
  }
}
