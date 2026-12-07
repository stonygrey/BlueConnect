// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// One AD structure of advertising data or a scan response: a length byte, a
/// type byte, and length - 1 bytes of data (Core spec Vol 3 Part C section
/// 11).
public struct AdStructure: Sendable, Equatable {
    /// The index of the structure's length byte in the bytes parsed.
    public let offset: Int
    /// The AD type, the byte after the length byte.
    public let type: UInt8
    /// The bytes after the type byte.
    public let data: Data

    public init(offset: Int, type: UInt8, data: Data) {
        self.offset = offset
        self.type = type
        self.data = data
    }

    /// The index after the structure's last byte.
    public var end: Int { offset + 2 + data.count }
}

/// The result of `AdStructures.parse`.
public struct AdParseResult: Sendable, Equatable {
    /// The complete structures, in order.
    public let structures: [AdStructure]
    /// The offset of a structure whose length runs past the end of the
    /// input; nil when there is none. The structure is not in `structures`.
    public let truncatedAt: Int?
    /// The offset at which the walk stopped: at a zero length byte, at a
    /// truncated structure, or at the end of the input.
    public let significantLength: Int
}

/// The advertising data and the scan response of a record that a platform
/// reported as one.
public struct SplitRecord: Sendable, Equatable {
    public let advertisingData: Data
    public let scanResponse: Data
}

/// Parsing of advertising data and scan responses. It reads the AD structure
/// layout only, and does not decode the data of any type.
public enum AdStructures {
    /// The largest advertising data or scan response of a legacy PDU, in bytes.
    public static let legacyLimit = 31

    /// Walks the AD structures of `bytes` from offset 0. A length byte of 0
    /// ends the significant part, because what follows it is zero padding.
    public static func parse(_ bytes: Data) -> AdParseResult {
        let input = [UInt8](bytes)
        var structures: [AdStructure] = []
        var offset = 0
        while offset < input.count {
            let length = Int(input[offset])
            if length == 0 {
                break
            }
            let end = offset + 1 + length
            if end > input.count {
                return AdParseResult(structures: structures, truncatedAt: offset, significantLength: offset)
            }
            structures.append(
                AdStructure(offset: offset, type: input[offset + 1], data: Data(input[(offset + 2)..<end])))
            offset = end
        }
        return AdParseResult(structures: structures, truncatedAt: nil, significantLength: offset)
    }

    /// Splits a record that a platform reports as the advertising data
    /// followed directly by the scan response, as Android does for a legacy
    /// packet. Each structure end, and 0, is a candidate boundary when
    /// neither part would exceed `legacyLimit`. Returns nil unless exactly one
    /// candidate exists, or when a structure is truncated. A BlueConnect record
    /// of 43 or 49 bytes splits at 25, and the 25-byte advertising data alone
    /// does not split, because 0 and 25 are both candidates.
    public static func splitJoinedRecord(_ bytes: Data) -> SplitRecord? {
        let parsed = parse(bytes)
        guard parsed.truncatedAt == nil else { return nil }
        let length = parsed.significantLength
        let candidates = ([0] + parsed.structures.map(\.end)).filter {
            $0 <= legacyLimit && length - $0 <= legacyLimit
        }
        guard candidates.count == 1, let boundary = candidates.first else { return nil }
        let input = [UInt8](bytes)
        return SplitRecord(
            advertisingData: Data(input[0..<boundary]), scanResponse: Data(input[boundary..<length]))
    }

    /// The 128-bit UUID in 16 little-endian bytes, in the 8-4-4-4-12 form with
    /// upper-case hex. Returns nil unless `bytes` has 16 bytes.
    public static func uuid128(_ bytes: Data) -> String? {
        guard bytes.count == 16 else { return nil }
        let hex = bytes.reversed().map { String(format: "%02X", $0) }.joined()
        let groups = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { range in
            String(hex.dropFirst(range.lowerBound).prefix(range.count))
        }
        return groups.joined(separator: "-")
    }
}

/// The data of a Manufacturer Specific Data structure (AD type 0xFF): the
/// little-endian company id and the bytes after it.
public struct ManufacturerData: Sendable, Equatable {
    public let companyId: UInt16
    public let payload: Data

    /// Returns nil when `data` is shorter than the company id.
    public init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }
        companyId = UInt16(bytes[0]) | UInt16(bytes[1]) << 8
        payload = Data(bytes[2...])
    }

    /// The status byte, format version, and tokens, parsed with
    /// `AdvertisedState.parse`. Nil when there is no status byte.
    public var state: AdvertisedState? { AdvertisedState.parse(payload) }
}
