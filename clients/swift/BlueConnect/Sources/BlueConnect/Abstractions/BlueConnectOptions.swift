// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// Values shared with the firmware.
public enum BlueConnectConstants {
    public static let scannerExpiration: Duration = .seconds(60)
    public static let linkServiceUuid = ProductConstants.serviceUuid
    public static let linkRxCharacteristicUuid = ProductConstants.rxCharacteristicUuid
    public static let linkTxCharacteristicUuid = ProductConstants.txCharacteristicUuid
    public static let manufacturerCompanyId = ProductConstants.manufacturerCompanyId
    public static let lowPrivilegeRegisteredFlag: UInt8 = 0x01
    public static let highPrivilegeRegisteredFlag: UInt8 = 0x02
    public static let securedStatusMask: UInt8 = lowPrivilegeRegisteredFlag | highPrivilegeRegisteredFlag
    /// The model code is bits 7 to 5 of the status byte: the byte shifted
    /// right by this count. Bits 4 to 2 are reserved.
    public static let modelStatusShift: UInt8 = 5
    /// The format version of the manufacturer data, the byte after the status
    /// byte. Version 1 is followed by two identity tokens, low slot then high.
    public static let advertisementFormatVersion: UInt8 = 0x01
    public static let identityTokenNonceLength = 4
    public static let identityTokenTagLength = 4
    /// One identity token: a nonce followed by a truncated MAC.
    public static let identityTokenLength = identityTokenNonceLength + identityTokenTagLength
    /// Shown for a device that advertises no name. The firmware advertises
    /// its serial number only while it is in registration mode.
    public static let anonymousDeviceName = ProductConstants.deviceName

    /// The name shown for a device: "<name> NNNN" when it advertises its
    /// serial number NNNN as its local name, and "<name>" when it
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
    /// When true, a link logs each request and response as plaintext, in a
    /// `_BLE_IO plain` line beside the `message` line that holds the same bytes
    /// encrypted. It is true by default but may be disabled if necessary. A log
    /// then holds everything the commands carried, so a product whose commands
    /// carry secrets sets it to false. `SecurePeripheral.init` copies the
    /// value, so a session keeps the setting it was created with.
    public var logPlaintext = true
    public var serviceUuid = BlueConnectConstants.linkServiceUuid
    public var rxCharacteristicUuid = BlueConnectConstants.linkRxCharacteristicUuid
    public var txCharacteristicUuid = BlueConnectConstants.linkTxCharacteristicUuid
    public var manufacturerCompanyId = BlueConnectConstants.manufacturerCompanyId

    public init() {}
}
