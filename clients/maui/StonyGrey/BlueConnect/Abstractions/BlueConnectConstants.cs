// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

public static class BlueConnectConstants
{
    public const int ScannerExpirationSeconds = 60;

    /// <summary>
    /// The GATT service of the link, which the firmware advertises in its
    /// scan response.
    /// </summary>
    public const string LinkServiceUuid = ProductConstants.ServiceUuid;

    /// <summary>The RX characteristic of the link service: the central writes framed requests here.</summary>
    public const string LinkRxCharacteristicUuid = ProductConstants.RxCharacteristicUuid;

    /// <summary>The TX characteristic of the link service: the peripheral notifies framed responses here.</summary>
    public const string LinkTxCharacteristicUuid = ProductConstants.TxCharacteristicUuid;

    /// <summary>
    /// Company id of the advertised manufacturer data (0xFFFF is the
    /// Bluetooth SIG value reserved for internal use / testing).
    /// </summary>
    public const ushort ManufacturerCompanyId = ProductConstants.ManufacturerCompanyId;

    /// <summary>Manufacturer-data status: a low-privilege client is pinned.</summary>
    public const byte LowPrivilegeRegisteredFlag = 0x01;

    /// <summary>Manufacturer-data status: a high-privilege client is pinned.</summary>
    public const byte HighPrivilegeRegisteredFlag = 0x02;

    /// <summary>
    /// Any registration slot pinned (drives the scan-list padlock). Bits 4 to 2
    /// of the status byte are reserved; the firmware sends them as zero.
    /// </summary>
    public const byte SecuredStatusMask = LowPrivilegeRegisteredFlag | HighPrivilegeRegisteredFlag;

    /// <summary>
    /// The model code is bits 7 to 5 of the status byte: the byte shifted
    /// right by this count, then masked with <see cref="ModelStatusMask"/>.
    /// </summary>
    public const int ModelStatusShift = 5;

    public const int ModelStatusMask = 0x07;

    /// <summary>
    /// Format version of the manufacturer data, the byte after the status
    /// byte. Version 1 is followed by two identity tokens, low slot then high.
    /// </summary>
    public const byte AdvertisementFormatVersion = 0x01;

    /// <summary>Length of one identity token: a nonce followed by a truncated MAC.</summary>
    public const int IdentityTokenLength = IdentityTokenNonceLength + IdentityTokenTagLength;

    public const int IdentityTokenNonceLength = 4;

    public const int IdentityTokenTagLength = 4;

    /// <summary>
    /// Shown for a device that advertises no name. The firmware advertises
    /// its serial number only while it is in registration mode.
    /// </summary>
    public const string AnonymousDeviceName = ProductConstants.DeviceName;

    /// <summary>
    /// The name shown for a device: "<name> NNNN" when it advertises its
    /// serial number NNNN as its local name, "<name>" when it advertises
    /// none. The firmware sends only the digits, to save advertising bytes.
    /// </summary>
    public static string DisplayName(string? advertisedName)
        => string.IsNullOrEmpty(advertisedName) ? AnonymousDeviceName
            : advertisedName.StartsWith(AnonymousDeviceName, StringComparison.Ordinal) ? advertisedName
            : $"{AnonymousDeviceName} {advertisedName}";
}
