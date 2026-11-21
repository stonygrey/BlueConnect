// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

public record struct Rssi(int ValueDbm, int MinDbm, int MaxDbm)
{
    public static readonly Rssi Empty = new(0, 0, 0);
}

/// <summary>
/// The manufacturer data of one advertisement, after the company
/// id: a status byte, a format version, and the identity tokens.
/// </summary>
public readonly record struct AdvertisedState(bool IsSecured, ReadOnlyMemory<byte> IdentityTokens)
{
    /// <summary>
    /// Parses the bytes that follow the company id. Returns null when there
    /// is no status byte. The tokens are empty unless the format version is
    /// the one this library understands.
    /// </summary>
    public static AdvertisedState? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 1)
        {
            return null;
        }

        var secured = (payload[0] & BlueConnectConstants.SecuredStatusMask) != 0;
        const int tokensLength = 2 * BlueConnectConstants.IdentityTokenLength;
        var tokens = payload.Length >= 2 + tokensLength && payload[1] == BlueConnectConstants.AdvertisementFormatVersion
            ? payload.Slice(2, tokensLength).ToArray()
            : ReadOnlyMemory<byte>.Empty;
        return new AdvertisedState(secured, tokens);
    }
}

public interface IAdvertisement : IEquatable<IAdvertisement>
{
    /// <summary>
    /// Identifies the device. For a device that the scanner recognizes by
    /// one of its <see cref="IScanner.IdentityKeys"/>, the id stays the same
    /// when the device changes address. For any other device it is the
    /// <see cref="PlatformId"/>, which changes with the address.
    /// </summary>
    string Id { get; }

    /// <summary>
    /// The id the platform reported for the last advertisement: the address on
    /// Android and Windows, and a 128-bit identifier on iOS. It changes with
    /// the device's address. It is here for logs.
    /// </summary>
    string PlatformId { get; }

    string LocalName { get; }

    bool IsConnectable { get; }

    /// <summary>
    /// True when the device advertises that it is paired. Advertisements are
    /// unauthenticated, so this is a hint for the UI. The link layer does the
    /// enforcement, and sessions are encrypted whether or not the flag is set.
    /// </summary>
    bool IsSecured { get; }

    /// <summary>
    /// The advertised identity tokens, low slot then high, each <see
    /// cref="BlueConnectConstants.IdentityTokenLength"/> bytes. Empty when the
    /// advertisement carries none. Only the client pinned in a slot can verify
    /// that slot's token.
    /// </summary>
    ReadOnlyMemory<byte> IdentityTokens { get; }

    Rssi Rssi { get; }

    DateTimeOffset Timestamp { get; }
}
