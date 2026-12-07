// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

public class BlueConnectOptions
{
    public static readonly BlueConnectOptions Empty = new();

    public int ConnectTimeoutSeconds { get; set; } = 15;

    /// <summary>Timeout for the Noise handshake and for the response to each command.</summary>
    public int CommandTimeoutSeconds { get; set; } = 10;

    /// <summary>
    /// How long one <c>Connect</c> call retries after a failed attempt.
    /// Attempts repeat a second apart until one succeeds or this window runs
    /// out, and the last failure is then reported. 0 retries until the caller
    /// cancels. This covers a device briefly out of range and the platform
    /// stack's sporadic failures, such as Android's GATT status 133.
    /// </summary>
    public int ConnectRetryTimeoutSeconds { get; set; } = 30;

    /// <summary>
    /// When true, connect retries also stop once the scanner has not heard the
    /// device within <see
    /// cref="BlueConnectConstants.ScannerExpirationSeconds"/>. Needs a running
    /// scan, so leave it off for clients that connect without scanning.
    /// </summary>
    public bool RetryOnlyWhileAdvertising { get; set; }

    /// <summary>Lower bound (inclusive) of the random wait between test cycles.</summary>
    public int MinCycleDelaySeconds { get; set; } = 1;

    /// <summary>Upper bound (inclusive) of the random wait between test cycles.</summary>
    public int MaxCycleDelaySeconds { get; set; } = 5;

    /// <summary>
    /// When true, the link logs each request and response as plaintext, in a
    /// <c>_BLE_IO plain</c> line beside the <c>message</c> line that holds the
    /// same bytes encrypted. It is true by default but may be disabled if
    /// necessary. A log then holds everything the commands carried, so a
    /// product whose commands carry secrets sets it to false. The Zaffre app
    /// sets it from its link log switch.
    /// </summary>
    public bool LogPlaintext { get; set; } = true;

    /// <summary>
    /// GATT service the scanner filters on and the peripheral binds at connect.
    /// Defaults to <see cref="BlueConnectConstants.LinkServiceUuid"/>.
    /// </summary>
    public Guid ServiceUuid { get; set; } = Guid.Parse(BlueConnectConstants.LinkServiceUuid);

    /// <summary>
    /// Characteristic the central writes (Write Request). Defaults to <see cref="BlueConnectConstants.LinkRxCharacteristicUuid"/>.
    /// </summary>
    public Guid RxCharacteristicUuid { get; set; } = Guid.Parse(BlueConnectConstants.LinkRxCharacteristicUuid);

    /// <summary>
    /// Characteristic the peripheral notifies on. Defaults to <see cref="BlueConnectConstants.LinkTxCharacteristicUuid"/>.
    /// </summary>
    public Guid TxCharacteristicUuid { get; set; } = Guid.Parse(BlueConnectConstants.LinkTxCharacteristicUuid);

    /// <summary>
    /// Company id in advertised manufacturer data (status byte: registration
    /// slots). Must match the firmware. Default 0xFFFF
    /// (Bluetooth SIG reserved / testing).
    /// </summary>
    public ushort ManufacturerCompanyId { get; set; } = BlueConnectConstants.ManufacturerCompanyId;
}
