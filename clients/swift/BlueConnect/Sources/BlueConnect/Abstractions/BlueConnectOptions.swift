// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// Values shared with the firmware.
public enum BlueConnectConstants {
    public static let scannerExpiration: Duration = .seconds(60)
    public static let verdigrisServiceUuid = "2B200001-465F-4625-94D8-37EC5C99BFB3"
    public static let verdigrisRxCharacteristicUuid = "2B200002-465F-4625-94D8-37EC5C99BFB3"
    public static let verdigrisTxCharacteristicUuid = "2B200003-465F-4625-94D8-37EC5C99BFB3"
    public static let manufacturerCompanyId: UInt16 = 0xFFFF
    public static let lowPrivilegePairedFlag: UInt8 = 0x01
    public static let highPrivilegePairedFlag: UInt8 = 0x02
    public static let securedStatusMask: UInt8 = lowPrivilegePairedFlag | highPrivilegePairedFlag
    /// The format version of the manufacturer data, the byte after the status
    /// byte. Version 1 is followed by two identity tokens, low slot then high.
    public static let advertisementFormatVersion: UInt8 = 0x01
    public static let identityTokenNonceLength = 4
    public static let identityTokenTagLength = 4
    /// One identity token: a nonce followed by a truncated MAC.
    public static let identityTokenLength = identityTokenNonceLength + identityTokenTagLength
    /// Shown for a device that advertises no name. The firmware advertises
    /// its serial number only while it is in pairing mode.
    public static let anonymousDeviceName = "Verdigris"

    /// The name shown for a device: "Verdigris NNNN" when it advertises its
    /// serial number NNNN as its local name, and "Verdigris" when it
    /// advertises none. The firmware sends only the digits, to save
    /// advertising bytes.
    public static func displayName(_ advertisedName: String?) -> String {
        guard let advertisedName, !advertisedName.isEmpty else { return anonymousDeviceName }
        return advertisedName.hasPrefix(anonymousDeviceName) ? advertisedName : "\(anonymousDeviceName) \(advertisedName)"
    }
}

/// Connection and command policy. The app uses the defaults as they stand;
/// there is no configuration file.
public struct BlueConnectOptions: Sendable {
    public var connectTimeout: Duration = .seconds(15)
    public var commandTimeout: Duration = .seconds(10)
    /// The whole retry window. Zero retries until cancelled.
    public var connectRetryTimeout: Duration = .seconds(30)
    public var retryOnlyWhileAdvertising = true
    public var minCycleDelay: Duration = .seconds(1)
    public var maxCycleDelay: Duration = .seconds(5)
    public var isEchoVerificationEnabled = true
    public var serviceUuid = BlueConnectConstants.verdigrisServiceUuid
    public var rxCharacteristicUuid = BlueConnectConstants.verdigrisRxCharacteristicUuid
    public var txCharacteristicUuid = BlueConnectConstants.verdigrisTxCharacteristicUuid
    public var manufacturerCompanyId = BlueConnectConstants.manufacturerCompanyId

    public init() {}
}
