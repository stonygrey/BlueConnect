// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

public record struct Rssi(int ValueDbm, int MinDbm, int MaxDbm)
{
    public static readonly Rssi Empty = new(0, 0, 0);
}

/// <summary>
/// The manufacturer data of one advertisement, after the company
/// id: a status byte, a format version, and the identity tokens. The status
/// byte gives the registration state in bits 0 and 1, reserved bits in bits 4 to 2,
/// and the model code in bits 7 to 5.
/// </summary>
public readonly record struct AdvertisedState(bool IsSecured, ReadOnlyMemory<byte> IdentityTokens, int Model = 0)
{
    /// <summary>The status byte as it was advertised.</summary>
    public byte Status { get; init; }

    /// <summary>The format version, the byte after the status byte; null when the payload ends at the status byte.</summary>
    public byte? FormatVersion { get; init; }

    /// <summary>Bits 4 to 2 of the status byte, which the firmware sends as zero.</summary>
    public int Reserved => (Status >> 2) & 0x07;

    /// <summary>Bit 0 of the status byte: a client is pinned in the low slot.</summary>
    public bool LowPinned => (Status & BlueConnectConstants.LowPrivilegeRegisteredFlag) != 0;

    /// <summary>Bit 1 of the status byte: a client is pinned in the high slot.</summary>
    public bool HighPinned => (Status & BlueConnectConstants.HighPrivilegeRegisteredFlag) != 0;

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
        var model = (payload[0] >> BlueConnectConstants.ModelStatusShift) & BlueConnectConstants.ModelStatusMask;
        return new AdvertisedState(secured, tokens, model)
        {
            Status = payload[0],
            FormatVersion = payload.Length >= 2 ? payload[1] : null,
        };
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
    /// True when the device advertises that it is registered. Advertisements are
    /// unauthenticated, so this is a hint for the UI. The link layer does the
    /// enforcement, and sessions are encrypted whether or not the flag is set.
    /// </summary>
    bool IsSecured { get; }

    /// <summary>
    /// The model code the device advertises, 0 to 7. 0 means that the device
    /// states no model. The firmware build sets the code, and the application
    /// gives each code its meaning. Every unit of a model sends the same code.
    /// </summary>
    int Model { get; }

    /// <summary>
    /// The advertised identity tokens, low slot then high, each <see
    /// cref="BlueConnectConstants.IdentityTokenLength"/> bytes. Empty when the
    /// advertisement carries none. Only the client pinned in a slot can verify
    /// that slot's token.
    /// </summary>
    ReadOnlyMemory<byte> IdentityTokens { get; }

    Rssi Rssi { get; }

    DateTimeOffset Timestamp { get; }

    /// <summary>
    /// What the scanner has recorded about this entry since it was created:
    /// packet counts, times, the token matches, and the packet details the
    /// platform reports. An advertisement that no scanner built, such as a
    /// test's, has <see cref="AdvertisementTrack.Empty"/>.
    /// </summary>
    AdvertisementTrack Track => AdvertisementTrack.Empty;
}
