// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// The current RSSI sample and the extremes seen so far, in dBm.
public struct Rssi: Sendable, Equatable {
    public let valueDbm: Int
    public let minDbm: Int
    public let maxDbm: Int

    public init(valueDbm: Int, minDbm: Int, maxDbm: Int) {
        self.valueDbm = valueDbm
        self.minDbm = minDbm
        self.maxDbm = maxDbm
    }

    public init(_ dbm: Int) {
        self.init(valueDbm: dbm, minDbm: dbm, maxDbm: dbm)
    }
}

/// The manufacturer data of one advertisement, after the company id: a status
/// byte, a format version, and the identity tokens.
public struct AdvertisedState: Sendable, Equatable {
    /// The status byte as advertised. Bits 7 to 5 are the model code, bits 4
    /// to 2 are reserved, bit 1 says the high slot is pinned and bit 0 the
    /// low slot.
    public let status: UInt8
    /// The byte after the status byte; nil when the manufacturer data ends
    /// after the status byte.
    public let formatVersion: UInt8?
    /// The two identity tokens, low slot then high. Empty unless the format
    /// version is `BlueConnectConstants.advertisementFormatVersion`.
    public let identityTokens: Data

    public init(status: UInt8, formatVersion: UInt8? = nil, identityTokens: Data) {
        self.status = status
        self.formatVersion = formatVersion
        self.identityTokens = identityTokens
    }

    /// Bit 0 or 1 of the status byte: at least one tier is pinned.
    public var isSecured: Bool { status & BlueConnectConstants.securedStatusMask != 0 }

    /// Bits 7 to 5 of the status byte: the model code, 0 to 7. 0 means that
    /// the device states no model.
    public var model: Int { Int(status >> BlueConnectConstants.modelStatusShift) }

    /// Bits 4 to 2 of the status byte, which the firmware sends as 0.
    public var reserved: Int { Int((status >> 2) & 0x07) }

    /// Bit 0 of the status byte: the low slot is pinned.
    public var lowPinned: Bool { status & BlueConnectConstants.lowPrivilegeRegisteredFlag != 0 }

    /// Bit 1 of the status byte: the high slot is pinned.
    public var highPinned: Bool { status & BlueConnectConstants.highPrivilegeRegisteredFlag != 0 }

    /// Parses the bytes that follow the company id. Returns nil when there is
    /// no status byte.
    public static func parse(_ payload: Data) -> AdvertisedState? {
        let bytes = [UInt8](payload)
        guard let status = bytes.first else { return nil }
        let tokensLength = 2 * BlueConnectConstants.identityTokenLength
        let hasTokens = bytes.count >= 2 + tokensLength && bytes[1] == BlueConnectConstants.advertisementFormatVersion
        return AdvertisedState(
            status: status, formatVersion: bytes.count >= 2 ? bytes[1] : nil,
            identityTokens: hasTokens ? Data(bytes[2..<(2 + tokensLength)]) : Data())
    }
}

/// The address type a platform reports for an advertiser.
public enum AddressType: Sendable, Equatable {
    case `public`
    case random
}

/// The fields of one advertisement as a platform reports them when it parses
/// the packet itself and gives no bytes, as CoreBluetooth does. Each field is
/// nil or empty when the packet did not carry it.
public struct ParsedAdvertisementFields: Sendable, Equatable {
    /// The manufacturer specific data, starting with the little-endian
    /// company id.
    public let manufacturerData: Data?
    /// The advertised service UUIDs, in the platform's string form.
    public let serviceUuids: [String]
    public let localName: String?
    /// The TX Power Level structure (AD type 0x0A), in dBm.
    public let txPowerLevel: Int?

    public init(manufacturerData: Data?, serviceUuids: [String], localName: String?, txPowerLevel: Int?) {
        self.manufacturerData = manufacturerData
        self.serviceUuids = serviceUuids
        self.localName = localName
        self.txPowerLevel = txPowerLevel
    }
}

/// What a backend reports about one packet beyond the fields every backend
/// has. Each field is nil where the platform does not report it. The registry
/// keeps the details of the last packet that supplied any.
public struct PacketDetails: Sendable, Equatable {
    /// The advertising data bytes, when the platform gives them apart from
    /// the scan response.
    public var advertisingData: Data?
    public var scanResponse: Data?
    /// The advertising data followed by the scan response, when the platform
    /// gives the two as one record and `AdStructures.splitJoinedRecord`
    /// could not find the boundary.
    public var joinedRecord: Data?
    /// The fields the platform parsed, when it gives no bytes.
    public var parsedFields: ParsedAdvertisementFields?
    /// True for a legacy advertising PDU, false for an extended one.
    public var isLegacy: Bool?
    /// 1 for LE 1M, 2 for LE 2M, 3 for LE Coded.
    public var primaryPhy: Int?
    /// The PHY of the auxiliary packets of an extended advertisement, with
    /// the same codes as `primaryPhy`.
    public var secondaryPhy: Int?
    /// The TX power the controller reports, in dBm.
    public var txPower: Int?
    public var addressType: AddressType?
    /// The PDU type name, such as "ADV_IND", where the platform reports it.
    public var pduType: String?

    public init(
        advertisingData: Data? = nil, scanResponse: Data? = nil, joinedRecord: Data? = nil,
        parsedFields: ParsedAdvertisementFields? = nil, isLegacy: Bool? = nil, primaryPhy: Int? = nil,
        secondaryPhy: Int? = nil, txPower: Int? = nil, addressType: AddressType? = nil, pduType: String? = nil
    ) {
        self.advertisingData = advertisingData
        self.scanResponse = scanResponse
        self.joinedRecord = joinedRecord
        self.parsedFields = parsedFields
        self.isLegacy = isLegacy
        self.primaryPhy = primaryPhy
        self.secondaryPhy = secondaryPhy
        self.txPower = txPower
        self.addressType = addressType
        self.pduType = pduType
    }
}

/// One scanned device as last seen. A value snapshot: the scanner publishes a
/// new one on every packet.
public struct Advertisement: Sendable, Equatable, Identifiable {
    /// Identifies the device. For a device that the scanner recognizes by one
    /// of its `BleScanner.identityKeys`, the id stays the same when the device
    /// changes address. For any other device it is `platformId`, which changes
    /// with the address.
    public let id: String
    /// The id the platform reported for the last advertisement: the
    /// `CBPeripheral` identifier on Apple platforms. The firmware advertises
    /// from a private address that changes, and this id changes with it.
    public let platformId: String
    public let localName: String
    public let isConnectable: Bool
    /// Bit 0 or 1 of the status byte: at least one tier is pinned.
    public let isSecured: Bool
    /// The model code the device advertises, 0 to 7. 0 means that the device
    /// states no model. The firmware build sets the code, and the application
    /// gives each code its meaning. Every unit of a model sends the same code.
    public let model: Int
    /// The advertised identity tokens, low slot then high; empty when the
    /// advertisement carries none.
    public let identityTokens: Data
    public let rssi: Rssi
    public let timestamp: Date
    /// The status byte and format version of the last packet that carried
    /// the manufacturer data; nil before the first such packet.
    public let state: AdvertisedState?
    /// The packets merged into this entry since the registry created it.
    public let packetCount: Int
    /// When the entry's first packet arrived.
    public let firstSeen: Date
    /// When the first packet at the current `platformId` arrived.
    public let addressSince: Date
    /// The distinct platform ids seen under this entry since it was created.
    public let addressesSeen: Int
    /// The advertising interval in milliseconds: the median of the entry's
    /// last 32 gaps between advertising events that are shorter than 1.5
    /// times the gap one eighth of the way up the sorted gaps; nil until a
    /// second advertising event.
    public let interval: Int?
    /// True when one of the scanner's identity keys for this device verifies
    /// the token in the low slot.
    public let lowTokenMatches: Bool
    /// The same for the high slot.
    public let highTokenMatches: Bool
    /// The backend's details of the last packet that supplied any.
    public let details: PacketDetails?

    public init(
        id: String, platformId: String, localName: String, isConnectable: Bool, isSecured: Bool,
        model: Int = 0, identityTokens: Data, rssi: Rssi, timestamp: Date, state: AdvertisedState? = nil,
        packetCount: Int = 1, firstSeen: Date? = nil, addressSince: Date? = nil, addressesSeen: Int = 1,
        interval: Int? = nil, lowTokenMatches: Bool = false, highTokenMatches: Bool = false,
        details: PacketDetails? = nil
    ) {
        self.id = id
        self.platformId = platformId
        self.localName = localName
        self.isConnectable = isConnectable
        self.isSecured = isSecured
        self.model = model
        self.identityTokens = identityTokens
        self.rssi = rssi
        self.timestamp = timestamp
        self.state = state
        self.packetCount = packetCount
        self.firstSeen = firstSeen ?? timestamp
        self.addressSince = addressSince ?? timestamp
        self.addressesSeen = addressesSeen
        self.interval = interval
        self.lowTokenMatches = lowTokenMatches
        self.highTokenMatches = highTokenMatches
        self.details = details
    }
}
