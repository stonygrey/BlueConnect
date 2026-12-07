// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';

import 'device_models.dart';

/// One label and its value.
final class FieldRow {
  const FieldRow(this.label, this.value, {this.mono = false});

  final String label;
  final String value;

  /// True when the value is an id or bytes, which the screen sets in a
  /// monospace font.
  final bool mono;

  @override
  String toString() => '$label: $value';
}

/// What a byte of a payload is, which sets its colour in the byte grid.
enum ByteRole { header, flags, company, status, version, lowToken, highToken, uuid, name, other, unused }

/// One line of the legend under a byte grid: the role's colour, the offsets
/// of its bytes, and what they are.
final class LegendEntry {
  const LegendEntry(this.role, this.offsets, this.label);

  final ByteRole role;

  /// The offsets as runs: "0–1, 3–4".
  final String offsets;
  final String label;
}

/// One card of a decoded payload or of the parsed fields: an AD structure, or
/// a field a platform parsed.
sealed class FieldCard {
  const FieldCard(this.title, {this.position});

  final String title;

  /// "type 0x01, bytes 0–2" for an AD structure; null for a parsed field,
  /// which has no offset.
  final String? position;
}

/// A manufacturer data entry. [status], [formatVersion] and [tokens] are set
/// for BlueConnect manufacturer data, and [rest] for any other with bytes
/// after the company id. The ranges are set for an AD structure only.
final class ManufacturerCard extends FieldCard {
  const ManufacturerCard({
    super.position,
    required this.companyId,
    this.companyRange,
    this.status,
    this.statusRange,
    this.formatVersion,
    this.versionRange,
    this.tokens = const [],
    this.rest,
  }) : super('Manufacturer data');

  /// The company id in hex, "0xFFFF".
  final String companyId;
  final String? companyRange;
  final StatusText? status;
  final String? statusRange;
  final String? formatVersion;
  final String? versionRange;
  final List<TokenText> tokens;

  /// The bytes after the company id in hex, for manufacturer data this app
  /// does not decode.
  final String? rest;
}

/// The Flags structure: its value in hex, and one line for each bit set.
final class FlagsCard extends FieldCard {
  const FlagsCard({super.position, required this.value, required this.bits}) : super('Flags');

  final String value;
  final List<String> bits;
}

/// The status byte: its hex, its eight bits from bit 7 to bit 0, and one row
/// for each field.
final class StatusText {
  const StatusText(this.hex, this.bits, this.rows);

  final String hex;
  final List<int> bits;
  final List<FieldRow> rows;
}

/// One identity token: its nonce and tag in hex, and "Match" or "No match".
final class TokenText {
  const TokenText(this.title, this.nonce, this.tag, this.verdict, {required this.matches, this.range});

  final String title;
  final String nonce;
  final String tag;
  final String verdict;

  /// True when one of the app's token keys verifies the tag.
  final bool matches;

  /// "bytes 9–16", for a token in an AD structure.
  final String? range;
}

/// A card that lists values.
final class ValuesCard extends FieldCard {
  const ValuesCard(super.title, this.values, {super.position, this.mono = false});

  final List<String> values;
  final bool mono;
}

/// One payload of the advertisement: the advertising data, the scan
/// response, or the two as one record.
final class Payload {
  const Payload(this.title, this.size, this.bytes, this.roles, this.legend, this.structures);

  final String title;

  /// "25 of 31 bytes", or "43 bytes" for a record with no limit of its own.
  final String size;
  final Uint8List bytes;

  /// The role of each cell of the byte grid. A payload with the 31-byte
  /// limit has 31 cells, and the cells after its bytes are
  /// [ByteRole.unused].
  final List<ByteRole> roles;
  final List<LegendEntry> legend;
  final List<FieldCard> structures;

  /// The number of cells the byte grid draws.
  int get cells => roles.length;
}

/// The text of the expanded row in the device list and of the Advertisement
/// screen, for one [Advertisement]: the summary, the Reception and Identity
/// lists, the decoded payloads and their byte grids where the platform
/// reports the bytes (Android), and the parsed fields where it reports
/// those instead (iOS and macOS). It does no drawing. A value that the
/// platform does not report gives no row.
final class AdvertisementText {
  const AdvertisementText(this.advertisement, {required this.now, required this.hasAddress});

  final Advertisement advertisement;

  /// The time against which ages are measured.
  final DateTime now;

  /// True where the platform id is the device's address (Android). On iOS
  /// and macOS it is a CoreBluetooth identifier, and the rows say
  /// "Identifier".
  final bool hasAddress;

  static const _legacy = AdStructures.legacyMaxLength;

  Advertisement get _a => advertisement;

  String get _addressWord => hasAddress ? 'Address' : 'Identifier';

  /// The rows of the selected row in the device list.
  List<FieldRow> summary() {
    final status = _a.status;
    final interval = _a.interval;
    final details = _a.details;
    return [
      ..._addressRows(),
      FieldRow('Recognized by', recognizedBy),
      if (status != null) FieldRow('Model', modelText(_a.model)),
      if (status != null) FieldRow('Slots pinned', slotsPinned(status)),
      FieldRow('Registration mode', registrationMode),
      FieldRow(
        'Packet',
        [
          pduType,
          _a.isConnectable ? 'connectable' : 'not connectable',
          phy(details?.primaryPhy, details?.secondaryPhy),
        ].nonNulls.join(', '),
      ),
      if (interval != null) FieldRow('Interval', '${interval.inMilliseconds} ms'),
      FieldRow('RSSI', _rssi),
    ];
  }

  /// The Reception section.
  List<FieldRow> reception() {
    final interval = _a.interval;
    final details = _a.details;
    final ago = now.difference(_a.timestamp).inMilliseconds / 1000;
    final pdu = pduType;
    final phyText = phy(details?.primaryPhy, details?.secondaryPhy);
    final tx = txPower;
    return [
      FieldRow('RSSI', _rssi),
      if (interval != null) FieldRow('Interval', '${interval.inMilliseconds} ms'),
      FieldRow('Packets', '${grouped(_a.packetCount)} in ${duration(now.difference(_a.firstSeen))}'),
      FieldRow('Last packet', '${(ago < 0 ? 0 : ago).toStringAsFixed(1)} s'),
      if (pdu != null) FieldRow('PDU type', details?.isLegacy == true ? '$pdu, legacy' : pdu),
      FieldRow('Connectable', _a.isConnectable ? 'Yes' : 'No'),
      if (phyText != null) FieldRow('PHY', phyText),
      if (tx != null) FieldRow('TX power', tx),
    ];
  }

  /// The Identity section.
  List<FieldRow> identity() => [
    FieldRow('Device id', _a.id, mono: true),
    FieldRow('Recognized by', recognizedBy),
    ..._addressRows(),
    FieldRow(hasAddress ? 'Addresses seen' : 'Identifiers seen', '${_a.addressesSeen}'),
  ];

  /// The address or identifier, its type where the platform reports one, and
  /// its age.
  List<FieldRow> _addressRows() {
    final type = addressType;
    return [
      FieldRow(_addressWord, _a.platformId, mono: true),
      if (type != null) FieldRow('Address type', type),
      FieldRow('$_addressWord age', duration(now.difference(_a.addressSince))),
    ];
  }

  /// "-56 dBm (-71 to -49)": the last reading, then the lowest and highest.
  String get _rssi => '${_a.rssi.valueDbm} dBm (${_a.rssi.minDbm} to ${_a.rssi.maxDbm})';

  /// "On" when the device advertises a local name other than the anonymous
  /// name, which it does in registration mode only.
  String get registrationMode => _a.localName == BlueConnectConstants.anonymousDeviceName ? 'Off' : 'On';

  /// The PDU type the platform reported or, for a legacy packet, the one its
  /// flags imply. A connectable legacy packet with advertising data is
  /// ADV_IND, because ADV_DIRECT_IND carries none.
  String? get pduType {
    final details = _a.details;
    if (details == null) return null;
    if (details.pduType != null) return details.pduType;
    return switch (details.isLegacy) {
      true when _a.isConnectable => 'ADV_IND',
      true when details.scanResponse != null => 'ADV_SCAN_IND',
      true => 'ADV_NONCONN_IND',
      false => 'Extended advertising',
      null => null,
    };
  }

  /// "LE 1M", or "LE 1M, secondary LE 2M" for an extended advertisement.
  static String? phy(int? primary, int? secondary) {
    String name(int phy) => switch (phy) {
      1 => 'LE 1M',
      2 => 'LE 2M',
      3 => 'LE Coded',
      _ => 'PHY $phy',
    };
    if (primary == null) return null;
    return secondary == null ? name(primary) : '${name(primary)}, secondary ${name(secondary)}';
  }

  /// The TX power the controller reported, else the TX Power Level structure
  /// of the payloads or of the parsed fields, else "None" where the platform
  /// reports TX power and the packet carried none.
  String? get txPower {
    final details = _a.details;
    if (details?.txPower != null) return '${details!.txPower} dBm';
    for (final payload in payloads()) {
      for (final structure in AdStructures.parse(payload.bytes).structures) {
        if (structure.type == _txPowerLevel && structure.data.isNotEmpty) return '${_signed(structure.data[0])} dBm';
      }
    }
    final level = details?.parsedFields?.txPowerLevel;
    if (level != null) return '$level dBm';
    return details?.reportsTxPower == true ? 'None' : null;
  }

  /// The address type, or null when the platform does not report it or the
  /// platform id is not an address. For an address the platform reports as
  /// random, the top two bits of its most significant byte give the kind of
  /// random address: 00 non-resolvable private, 01 resolvable private, 11
  /// static random, and 10 reserved. The bits of a public address carry no
  /// type, so they are decoded only after the random report. Android writes
  /// the most significant byte first.
  String? get addressType {
    if (!hasAddress) return null;
    return switch (_a.details?.addressType) {
      null => null,
      AddressType.public => 'Public',
      AddressType.random => switch (_mostSignificantByte(_a.platformId)) {
        null => 'Random',
        final msb => switch (msb >> 6) {
          0 => 'Non-resolvable private',
          1 => 'Resolvable private',
          2 => 'Reserved',
          _ => 'Static random',
        },
      },
    };
  }

  static int? _mostSignificantByte(String address) =>
      address.length < 2 ? null : int.tryParse(address.substring(0, 2), radix: 16);

  /// The payloads the platform reported, in the order received; empty when
  /// it reported no bytes.
  List<Payload> payloads() {
    final details = _a.details;
    if (details == null) return const [];
    return [
      if (details.advertisingData case final bytes?) _payload('Advertising data', bytes, _legacy),
      if (details.scanResponse case final bytes?) _payload('Scan response', bytes, _legacy),
      if (details.joinedRecord case final bytes?) _payload('Advertising data and scan response', bytes, null),
    ];
  }

  /// The cards of the parsed fields, for a platform that reports no bytes.
  /// Empty when the backend reported none.
  List<FieldCard> fieldCards() {
    final fields = _a.details?.parsedFields;
    if (fields == null) return const [];
    return [
      if (fields.manufacturerData case final data?) manufacturerCard(data),
      if (fields.serviceUuids.isNotEmpty) ValuesCard('Service UUIDs', fields.serviceUuids, mono: true),
      if (fields.localName case final name?) ValuesCard('Local name', [name]),
      if (fields.txPowerLevel case final level?) ValuesCard('TX power level', ['$level dBm']),
    ];
  }

  Payload _payload(String title, Uint8List bytes, int? limit) {
    final record = AdStructures.parse(bytes);
    final count = limit == null || bytes.length > limit ? bytes.length : limit;
    final roles = [for (var i = 0; i < count; i++) i < bytes.length ? ByteRole.other : ByteRole.unused];
    final otherLabels = <(List<int>, String)>[];
    for (final structure in record.structures) {
      roles[structure.offset] = ByteRole.header;
      roles[structure.offset + 1] = ByteRole.header;
      final start = structure.offset + 2;
      void mark(int from, int length, ByteRole role) {
        for (var i = from; i < from + length && i < structure.end; i++) {
          roles[i] = role;
        }
      }

      switch (structure.type) {
        case _flags:
          mark(start, structure.data.length, ByteRole.flags);
        case _manufacturerData:
          mark(start, 2, ByteRole.company);
          if (_isProductLayout(structure.data)) {
            mark(start + 2, 1, ByteRole.status);
            mark(start + 3, 1, ByteRole.version);
            mark(start + 4, 8, ByteRole.lowToken);
            mark(start + 12, 8, ByteRole.highToken);
          } else if (structure.data.length > 2) {
            otherLabels.add(([for (var i = start + 2; i < structure.end; i++) i], 'Manufacturer data'));
          }
        case _incompleteUuid128 || _completeUuid128:
          mark(start, structure.data.length, ByteRole.uuid);
        case _shortenedLocalName || _completeLocalName:
          mark(start, structure.data.length, ByteRole.name);
        default:
          if (structure.data.isNotEmpty) {
            otherLabels.add(([for (var i = start; i < structure.end; i++) i], _typeName(structure.type)));
          }
      }
    }
    final legend = <LegendEntry>[];
    for (final role in ByteRole.values) {
      if (role == ByteRole.other) {
        for (final (offsets, label) in otherLabels) {
          legend.add(LegendEntry(role, ranges(offsets), label));
        }
        continue;
      }
      final offsets = [
        for (var i = 0; i < roles.length; i++)
          if (roles[i] == role) i,
      ];
      if (offsets.isEmpty) continue;
      final label = switch (role) {
        ByteRole.header => 'Length and type',
        ByteRole.flags => 'Flags',
        ByteRole.company => 'Company id',
        ByteRole.status => 'Status',
        ByteRole.version => 'Format version',
        ByteRole.lowToken => 'Low token',
        ByteRole.highToken => 'High token',
        ByteRole.uuid => 'Service UUID',
        ByteRole.name => 'Local name',
        ByteRole.other => '',
        ByteRole.unused => 'Unused',
      };
      legend.add(LegendEntry(role, ranges(offsets), label));
    }
    final size = limit != null ? '${bytes.length} of $limit bytes' : '${bytes.length} bytes';
    return Payload(title, size, bytes, roles, legend, [for (final s in record.structures) _structure(s)]);
  }

  FieldCard _structure(AdStructure structure) {
    final position = 'type 0x${hex8(structure.type)}, ${range(structure.offset, structure.end - 1)}';
    final data = structure.data;
    return switch (structure.type) {
      _flags => _flagsCard(data.isEmpty ? 0 : data[0], position),
      _manufacturerData => manufacturerCard(data, start: structure.offset + 2, position: position),
      _incompleteUuid128 || _completeUuid128 => ValuesCard(
        structure.type == _completeUuid128 ? '128-bit service UUIDs' : '128-bit service UUIDs, incomplete',
        [for (var i = 0; i + 16 <= data.length; i += 16) AdStructures.uuid128(data.sublist(i, i + 16))!],
        position: position,
        mono: true,
      ),
      _shortenedLocalName || _completeLocalName => ValuesCard(
        structure.type == _completeLocalName ? 'Complete local name' : 'Shortened local name',
        [String.fromCharCodes(data)],
        position: position,
      ),
      _txPowerLevel => ValuesCard('TX power level', [
        data.isEmpty ? '' : '${_signed(data[0])} dBm',
      ], position: position),
      _ => ValuesCard(_typeName(structure.type), [hexBytes(data)], position: position),
    };
  }

  static FlagsCard _flagsCard(int value, String position) {
    const names = [
      'LE Limited Discoverable',
      'LE General Discoverable',
      'BR/EDR not supported',
      'LE and BR/EDR controller',
      'LE and BR/EDR host',
    ];
    return FlagsCard(
      position: position,
      value: '0x${hex8(value)}',
      bits: [
        for (var bit = 0; bit < 8; bit++)
          if (value & (1 << bit) != 0) 'Bit $bit: ${bit < names.length ? names[bit] : 'Reserved'}',
      ],
    );
  }

  /// True for manufacturer data in this product's layout: the company id,
  /// the status byte, format version 1, and two tokens.
  static bool _isProductLayout(List<int> data) =>
      AdStructures.companyId(data) == BlueConnectConstants.manufacturerCompanyId &&
      data.length == 4 + 2 * BlueConnectConstants.identityTokenLength &&
      data[3] == BlueConnectConstants.advertisementFormatVersion;

  /// A manufacturer data entry, [data] starting with the company id. The
  /// BlueConnect layout is decoded only when the company id, the length and
  /// the format version all match it. [start] is the offset of [data] in its
  /// payload, which sets the ranges; null for a parsed field.
  ManufacturerCard manufacturerCard(List<int> data, {int? start, String? position}) {
    String? at(int first, int last) => start == null ? null : range(start + first, start + last);
    final company = AdStructures.companyId(data);
    final companyText = company == null ? hexBytes(data) : hex16(company);
    if (!_isProductLayout(data)) {
      return ManufacturerCard(
        position: position,
        companyId: companyText,
        companyRange: at(0, 1),
        rest: data.length > 2 ? hexBytes(data.sublist(2)) : null,
      );
    }
    final state = AdvertisedState.parse(data.sublist(2))!;
    const length = BlueConnectConstants.identityTokenLength;
    const nonceLength = BlueConnectConstants.identityTokenNonceLength;
    TokenText token(int slot) {
      final bytes = state.identityTokens.sublist(slot * length, (slot + 1) * length);
      final matches = slot == 0 ? _a.lowTokenMatches : _a.highTokenMatches;
      final first = 4 + slot * length;
      return TokenText(
        slot == 0 ? 'Low-slot token' : 'High-slot token',
        hexBytes(bytes.sublist(0, nonceLength)),
        hexBytes(bytes.sublist(nonceLength)),
        matches ? 'Match' : 'No match',
        matches: matches,
        range: at(first, first + length - 1),
      );
    }

    return ManufacturerCard(
      position: position,
      companyId: companyText,
      companyRange: at(0, 1),
      status: statusText(state.status),
      statusRange: at(2, 2),
      formatVersion: '${state.formatVersion}',
      versionRange: at(3, 3),
      tokens: [token(0), token(1)],
    );
  }

  /// The slots whose token one of the app's keys verifies: "High", "Low",
  /// "High, low", or "None", from the token matches the native registry
  /// worked out.
  String get recognizedBy => _slots(low: _a.lowTokenMatches, high: _a.highTokenMatches);

  static String _slots({required bool low, required bool high}) => switch ((high, low)) {
    (true, true) => 'High, low',
    (true, false) => 'High',
    (false, true) => 'Low',
    (false, false) => 'None',
  };

  /// The status byte's hex, bits and fields.
  static StatusText statusText(int status) => StatusText(
    '0x${hex8(status)}',
    [for (var bit = 7; bit >= 0; bit--) (status >> bit) & 1],
    [
      FieldRow('Bits 7–5', 'Model ${modelText(AdvertisedStatus.model(status))}'),
      FieldRow('Bits 4–2', 'Reserved, ${AdvertisedStatus.reserved(status)}'),
      FieldRow('Bit 1', AdvertisedStatus.highPinned(status) ? 'High pinned' : 'High empty'),
      FieldRow('Bit 0', AdvertisedStatus.lowPinned(status) ? 'Low pinned' : 'Low empty'),
    ],
  );

  /// The model code and the kit's name from [DeviceModels]: "1, nRF52840".
  /// Code 0, which states no model, and a code the table does not list are
  /// the code alone.
  static String modelText(int model) {
    final name = DeviceModels.name(model);
    return name == null ? '$model' : '$model, $name';
  }

  /// The pinned slots: "High", "Low", "High, low", or "None".
  static String slotsPinned(int status) =>
      _slots(low: AdvertisedStatus.lowPinned(status), high: AdvertisedStatus.highPinned(status));

  /// The payloads in hex, one line each, for Copy as hex and Share.
  static String hex(List<Payload> payloads) =>
      payloads.map((p) => '${p.title} (${p.bytes.length} bytes): ${hexBytes(p.bytes)}').join('\n');

  /// The name of the shared file: "zaffre-advertisement-20261202-141500.txt",
  /// in local time.
  static String fileName(DateTime time) {
    final t = time.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'zaffre-advertisement-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}.txt';
  }

  /// "45 s", "2 min 14 s", or "1 h 3 min".
  static String duration(Duration d) {
    final seconds = d.isNegative ? 0 : d.inSeconds;
    if (seconds < 60) return '$seconds s';
    if (seconds < 3600) return '${seconds ~/ 60} min ${seconds % 60} s';
    return '${seconds ~/ 3600} h ${seconds % 3600 ~/ 60} min';
  }

  /// [n] with a comma between each group of three digits: "1,284".
  static String grouped(int n) {
    final digits = n.abs().toString();
    final buffer = StringBuffer(n < 0 ? '-' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }

  /// "bytes 3–24", or "byte 7" for one byte.
  static String range(int first, int last) => first == last ? 'byte $first' : 'bytes $first–$last';

  /// Offsets as runs: "0–1, 3–4".
  static String ranges(List<int> offsets) {
    final runs = <String>[];
    var i = 0;
    while (i < offsets.length) {
      var j = i;
      while (j + 1 < offsets.length && offsets[j + 1] == offsets[j] + 1) {
        j++;
      }
      runs.add(i == j ? '${offsets[i]}' : '${offsets[i]}–${offsets[j]}');
      i = j + 1;
    }
    return runs.join(', ');
  }

  static String _typeName(int type) => type == _txPowerLevel ? 'TX power level' : 'Type 0x${hex8(type)}';

  static int _signed(int byte) => byte >= 0x80 ? byte - 0x100 : byte;

  static String hex8(int b) => (b & 0xFF).toRadixString(16).padLeft(2, '0').toUpperCase();

  static String hex16(int v) => '0x${(v & 0xFFFF).toRadixString(16).padLeft(4, '0').toUpperCase()}';

  /// The bytes in upper-case hex, separated by spaces.
  static String hexBytes(List<int> bytes) => bytes.map(hex8).join(' ');

  static const _flags = 0x01;
  static const _incompleteUuid128 = 0x06;
  static const _completeUuid128 = 0x07;
  static const _shortenedLocalName = 0x08;
  static const _completeLocalName = 0x09;
  static const _txPowerLevel = 0x0A;
  static const _manufacturerData = 0xFF;
}
