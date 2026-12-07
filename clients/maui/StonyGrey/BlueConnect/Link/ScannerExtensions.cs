// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Microsoft.Extensions.Logging;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

namespace StonyGrey.BlueConnect.Link;

/// <summary>
/// Adds <see cref="CreateSecurePeripheral"/> to every <see cref="IScanner"/>.
/// The method is here so that the scanner libraries have no reference to
/// this assembly.
/// </summary>
public static class ScannerExtensions
{
    /// <summary>
    /// Creates an <see cref="ISecurePeripheral"/> for a scanned advertisement. The returned
    /// instance owns the underlying <see cref="IPeripheral"/>: dispose it to
    /// dispose both. Every session is encrypted with the
    /// <paramref name="security"/> credentials; the Noise handshake runs on the
    /// first command after connecting.
    /// </summary>
    public static ISecurePeripheral CreateSecurePeripheral(
        this IScanner scanner,
        IAdvertisement advertisement,
        BlueConnectOptions options,
        ILogger logger,
        LinkSecurity security)
    {
        ArgumentNullException.ThrowIfNull(scanner);
        ArgumentNullException.ThrowIfNull(security);

        return new SecurePeripheral(scanner.CreatePeripheral(advertisement), options, logger, security);
    }
}
