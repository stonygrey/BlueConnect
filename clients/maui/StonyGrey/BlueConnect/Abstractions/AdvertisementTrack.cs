// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

/// <summary>The kind of device address a platform reports.</summary>
public enum BleAddressType
{
    Public,
    Random,
}

/// <summary>
/// The fields of an advertisement that a platform reports after parsing it
/// itself, without the bytes. CoreBluetooth reports an advertisement this
/// way. Each field is null when the platform did not report it.
/// </summary>
/// <param name="LocalName">The advertised local name, as the platform gives it.</param>
/// <param name="ManufacturerData">The manufacturer data, starting with the little-endian company id.</param>
/// <param name="ServiceUuids">The advertised service UUIDs, as upper-case hex strings.</param>
/// <param name="TxPowerLevel">The value of the TX Power Level field, in dBm.</param>
public sealed record AdvertisedFields(
    string? LocalName = null,
    ReadOnlyMemory<byte>? ManufacturerData = null,
    IReadOnlyList<string>? ServiceUuids = null,
    int? TxPowerLevel = null)
{
    /// <summary>Each field of <paramref name="newer"/> that is present, and this one's other fields.</summary>
    public AdvertisedFields Merge(AdvertisedFields newer) => new(
        newer.LocalName ?? LocalName,
        newer.ManufacturerData ?? ManufacturerData,
        newer.ServiceUuids ?? ServiceUuids,
        newer.TxPowerLevel ?? TxPowerLevel);
}

/// <summary>
/// What a platform backend reports about one packet beyond the fields of
/// <see cref="IAdvertisement"/>. Each member is null when the platform does
/// not report it. A backend passes one to <c>ScannerBase.Observe</c>, and the
/// scanner keeps each member from the last packet that supplied it.
/// </summary>
public sealed record PacketDetails
{
    /// <summary>The value of <see cref="TxPower"/> that says the controller reported no TX power. Android and the HCI LE Extended Advertising Report use 127 for this.</summary>
    public const int TxPowerNotPresent = 127;

    public static readonly PacketDetails None = new();

    /// <summary>The advertising data bytes, with zero padding removed.</summary>
    public ReadOnlyMemory<byte>? AdvertisingData { get; init; }

    /// <summary>The scan response bytes, with zero padding removed.</summary>
    public ReadOnlyMemory<byte>? ScanResponse { get; init; }

    /// <summary>
    /// The advertising data and the scan response as one record, for a
    /// platform that joins the two and a packet where
    /// <see cref="AdStructures.SplitJoinedRecord"/> could not find the boundary.
    /// </summary>
    public ReadOnlyMemory<byte>? JoinedRecord { get; init; }

    /// <summary>The fields of a platform that reports no bytes.</summary>
    public AdvertisedFields? Fields { get; init; }

    /// <summary>True for a legacy advertising PDU, false for extended advertising.</summary>
    public bool? IsLegacy { get; init; }

    /// <summary>The primary PHY: 1 is LE 1M, 2 is LE 2M, 3 is LE Coded.</summary>
    public int? PrimaryPhy { get; init; }

    /// <summary>The secondary PHY of an extended advertisement, with the codes of <see cref="PrimaryPhy"/>; 0 when it is unused.</summary>
    public int? SecondaryPhy { get; init; }

    /// <summary>The TX power the controller reported, in dBm, or <see cref="TxPowerNotPresent"/>.</summary>
    public int? TxPower { get; init; }

    public BleAddressType? AddressType { get; init; }

    /// <summary>The advertising PDU type, such as <c>ADV_IND</c>, where the platform reports it.</summary>
    public string? PduType { get; init; }

    /// <summary>
    /// True when <see cref="IAdvertisement.PlatformId"/> is the device's
    /// address. CoreBluetooth reports an identifier of its own instead.
    /// </summary>
    public bool PlatformIdIsAddress { get; init; }

    /// <summary>
    /// True for a packet that is a scan response and that the platform
    /// reports apart from its advertisement, as Windows does. The scanner
    /// counts it as a packet and leaves it out of the interval, because it
    /// follows its advertisement by about a millisecond.
    /// </summary>
    public bool IsScanResponse { get; init; }

    /// <summary>
    /// This packet's details, with each member that <paramref name="newer"/>
    /// supplies replaced. The bytes are replaced as a group: a packet that
    /// supplies the advertising data or the scan response clears the joined
    /// record, and a joined record clears the two parts.
    /// </summary>
    public PacketDetails Merge(PacketDetails newer)
    {
        var parts = newer.AdvertisingData is not null || newer.ScanResponse is not null;
        return new PacketDetails
        {
            AdvertisingData = parts ? newer.AdvertisingData ?? (JoinedRecord is null ? AdvertisingData : null)
                : newer.JoinedRecord is not null ? null : AdvertisingData,
            ScanResponse = parts ? newer.ScanResponse ?? (JoinedRecord is null ? ScanResponse : null)
                : newer.JoinedRecord is not null ? null : ScanResponse,
            JoinedRecord = parts ? null : newer.JoinedRecord ?? JoinedRecord,
            Fields = newer.Fields is { } fields ? Fields?.Merge(fields) ?? fields : Fields,
            IsLegacy = newer.IsLegacy ?? IsLegacy,
            PrimaryPhy = newer.PrimaryPhy ?? PrimaryPhy,
            SecondaryPhy = newer.SecondaryPhy ?? SecondaryPhy,
            TxPower = newer.TxPower ?? TxPower,
            AddressType = newer.AddressType ?? AddressType,
            PduType = newer.PduType ?? PduType,
            PlatformIdIsAddress = newer.PlatformIdIsAddress,
            IsScanResponse = newer.IsScanResponse,
        };
    }
}

/// <summary>
/// What a scanner has recorded for one entry since the entry was created. An
/// entry that expires starts again from zero.
/// </summary>
/// <param name="PacketCount">Packets merged into the entry.</param>
/// <param name="FirstSeen">When the entry's first packet was received.</param>
/// <param name="AddressSince">When the first packet at the current <see cref="IAdvertisement.PlatformId"/> was received.</param>
/// <param name="AddressesSeen">Distinct platform ids seen under the entry.</param>
/// <param name="Interval">The advertising interval: the median of the last 32 or fewer gaps between advertising events that are shorter than 1.5 times the gap one eighth of the way up the sorted gaps; null until there is a gap.</param>
/// <param name="LowTokenMatches">True when one of the scanner's identity keys for this entry's id verifies the advertised low-slot token.</param>
/// <param name="HighTokenMatches">The same for the high slot.</param>
/// <param name="Status">The status byte of the last packet that had the manufacturer data.</param>
/// <param name="FormatVersion">The format version of the same packet.</param>
/// <param name="Packet">The details the platform reported, each from the last packet that supplied it.</param>
public sealed record AdvertisementTrack(
    int PacketCount,
    DateTimeOffset FirstSeen,
    DateTimeOffset AddressSince,
    int AddressesSeen,
    TimeSpan? Interval,
    bool LowTokenMatches,
    bool HighTokenMatches,
    byte? Status,
    byte? FormatVersion,
    PacketDetails Packet)
{
    public static readonly AdvertisementTrack Empty = new(0, default, default, 0, null, false, false, null, null, PacketDetails.None);
}
