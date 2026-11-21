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
    /// Bit 0 or 1 of the status byte: at least one tier is pinned.
    public let isSecured: Bool
    /// The two identity tokens, low slot then high. Empty unless the format
    /// version is `BlueConnectConstants.advertisementFormatVersion`.
    public let identityTokens: Data

    public init(isSecured: Bool, identityTokens: Data) {
        self.isSecured = isSecured
        self.identityTokens = identityTokens
    }

    /// Parses the bytes that follow the company id. Returns nil when there is
    /// no status byte.
    public static func parse(_ payload: Data) -> AdvertisedState? {
        let bytes = [UInt8](payload)
        guard let status = bytes.first else { return nil }
        let tokensLength = 2 * BlueConnectConstants.identityTokenLength
        let hasTokens = bytes.count >= 2 + tokensLength && bytes[1] == BlueConnectConstants.advertisementFormatVersion
        return AdvertisedState(
            isSecured: status & BlueConnectConstants.securedStatusMask != 0,
            identityTokens: hasTokens ? Data(bytes[2..<(2 + tokensLength)]) : Data())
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
    /// The advertised identity tokens, low slot then high; empty when the
    /// advertisement carries none.
    public let identityTokens: Data
    public let rssi: Rssi
    public let timestamp: Date

    public init(
        id: String, platformId: String, localName: String, isConnectable: Bool, isSecured: Bool,
        identityTokens: Data, rssi: Rssi, timestamp: Date
    ) {
        self.id = id
        self.platformId = platformId
        self.localName = localName
        self.isConnectable = isConnectable
        self.isSecured = isSecured
        self.identityTokens = identityTokens
        self.rssi = rssi
        self.timestamp = timestamp
    }
}
