// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

/// One AD structure of advertising data or a scan response (Core spec Vol 3
/// Part C section 11): a length byte, a type byte, and length - 1 data bytes.
final class AdStructure {
  const AdStructure(this.offset, this.type, this.data);

  /// The index of the structure's length byte in the bytes it was parsed from.
  final int offset;

  /// The AD type, the byte after the length byte.
  final int type;

  /// The bytes after the type byte.
  final Uint8List data;

  /// The index after the structure's last byte.
  int get end => offset + 2 + data.length;
}

/// The structures [AdStructures.parse] found, and where it stopped.
final class AdParseResult {
  const AdParseResult(this.structures, this.significantLength, this.truncatedAt);

  final List<AdStructure> structures;

  /// The offset at which the walk stopped: the length of the significant
  /// part. Any bytes after it are zero padding or a truncated structure.
  final int significantLength;

  /// The offset of a structure whose length runs past the end of the input;
  /// null when every structure is complete.
  final int? truncatedAt;
}

/// Parses the bytes of advertising data and scan responses. The functions
/// depend on no platform API. They do not decode the data of any AD type,
/// which is left to the caller.
abstract final class AdStructures {
  /// The most bytes a legacy advertising PDU carries in each of the
  /// advertising data and the scan response.
  static const legacyMaxLength = 31;

  /// Walks [bytes] from offset 0. A length byte of 0 ends the significant
  /// part, because the core spec defines the rest as zero padding. A
  /// structure whose length runs past the end of [bytes] is not returned,
  /// and [AdParseResult.truncatedAt] records its offset.
  static AdParseResult parse(List<int> bytes) {
    final structures = <AdStructure>[];
    var offset = 0;
    while (offset < bytes.length) {
      final length = bytes[offset] & 0xFF;
      if (length == 0) break;
      final end = offset + 1 + length;
      if (end > bytes.length) {
        return AdParseResult(structures, offset, offset);
      }
      structures.add(AdStructure(offset, bytes[offset + 1] & 0xFF, Uint8List.fromList(bytes.sublist(offset + 2, end))));
      offset = end;
    }
    return AdParseResult(structures, offset, null);
  }

  /// The company id at the start of manufacturer data, little-endian; null
  /// when [data] is shorter than two bytes.
  static int? companyId(List<int> data) => data.length < 2 ? null : (data[0] & 0xFF) | (data[1] & 0xFF) << 8;

  /// A 128-bit UUID from the 16 bytes an AD structure carries, which are
  /// little-endian. The result is the usual 8-4-4-4-12 form in upper-case hex.
  /// Returns null when [bytes] is not 16 bytes long.
  static String? uuid128(List<int> bytes) {
    if (bytes.length != 16) return null;
    final hex = bytes.reversed.map((b) => (b & 0xFF).toRadixString(16).padLeft(2, '0')).join().toUpperCase();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
