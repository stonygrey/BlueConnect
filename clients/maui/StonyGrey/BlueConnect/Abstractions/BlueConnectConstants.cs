// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

public static class BlueConnectConstants
{
    public const int ScannerExpirationSeconds = 60;

    /// <summary>
    /// The Verdigris GATT service (vendor UUID family), advertised
    /// by the Verdigris firmware in its scan response.
    /// </summary>
    public const string VerdigrisServiceUuid = "2B200001-465F-4625-94D8-37EC5C99BFB3";

    /// <summary>Verdigris RX characteristic: the central writes framed requests here.</summary>
    public const string VerdigrisRxCharacteristicUuid = "2B200002-465F-4625-94D8-37EC5C99BFB3";

    /// <summary>Verdigris TX characteristic: the peripheral notifies framed responses here.</summary>
    public const string VerdigrisTxCharacteristicUuid = "2B200003-465F-4625-94D8-37EC5C99BFB3";

    /// <summary>
    /// Company id of the advertised manufacturer data (0xFFFF is the
    /// Bluetooth SIG value reserved for internal use / testing).
    /// </summary>
    public const ushort ManufacturerCompanyId = 0xFFFF;

    /// <summary>Manufacturer-data status: a low-privilege client is pinned.</summary>
    public const byte LowPrivilegePairedFlag = 0x01;

    /// <summary>Manufacturer-data status: a high-privilege client is pinned.</summary>
    public const byte HighPrivilegePairedFlag = 0x02;

    /// <summary>
    /// Any pairing slot pinned (drives the scan-list padlock). The other bits
    /// of the status byte are reserved; the firmware sends them as zero.
    /// </summary>
    public const byte SecuredStatusMask = LowPrivilegePairedFlag | HighPrivilegePairedFlag;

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
    /// its serial number only while it is in pairing mode.
    /// </summary>
    public const string AnonymousDeviceName = "Verdigris";

    /// <summary>
    /// The name shown for a device: "Verdigris NNNN" when it advertises its
    /// serial number NNNN as its local name, "Verdigris" when it advertises
    /// none. The firmware sends only the digits, to save advertising bytes.
    /// </summary>
    public static string DisplayName(string? advertisedName)
        => string.IsNullOrEmpty(advertisedName) ? AnonymousDeviceName
            : advertisedName.StartsWith(AnonymousDeviceName, StringComparison.Ordinal) ? advertisedName
            : $"{AnonymousDeviceName} {advertisedName}";
}
