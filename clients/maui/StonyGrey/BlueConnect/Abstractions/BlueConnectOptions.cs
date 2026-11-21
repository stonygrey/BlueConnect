// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

public class BlueConnectOptions
{
    public static readonly BlueConnectOptions Empty = new();

    public int ConnectTimeoutSeconds { get; set; } = 15;

    /// <summary>Timeout for a command write and, when enabled, its echoed response.</summary>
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
    /// When true, the Echo command in each loop cycle carries a large random
    /// payload that spans several MTUs. When false it carries 16 bytes. The
    /// echoed payload is always compared byte for byte.
    /// </summary>
    public bool IsEchoVerificationEnabled { get; set; }

    /// <summary>
    /// GATT service the scanner filters on and the peripheral binds at connect.
    /// Defaults to the Verdigris service.
    /// </summary>
    public Guid ServiceUuid { get; set; } = Guid.Parse(BlueConnectConstants.VerdigrisServiceUuid);

    /// <summary>
    /// Characteristic the central writes (Write Request). Defaults to Verdigris RX.
    /// </summary>
    public Guid RxCharacteristicUuid { get; set; } = Guid.Parse(BlueConnectConstants.VerdigrisRxCharacteristicUuid);

    /// <summary>
    /// Characteristic the peripheral notifies on. Defaults to Verdigris TX.
    /// </summary>
    public Guid TxCharacteristicUuid { get; set; } = Guid.Parse(BlueConnectConstants.VerdigrisTxCharacteristicUuid);

    /// <summary>
    /// Company id in advertised manufacturer data (status byte: pairing
    /// slots). Must match the firmware. Default 0xFFFF
    /// (Bluetooth SIG reserved / testing).
    /// </summary>
    public ushort ManufacturerCompanyId { get; set; } = BlueConnectConstants.ManufacturerCompanyId;
}
