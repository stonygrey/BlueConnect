// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

/// <summary>
/// One AD structure of advertising data or a scan response (Core spec Vol 3
/// Part C section 11): a length byte, a type byte, and length - 1 data bytes.
/// </summary>
/// <param name="Offset">The index of the structure's length byte.</param>
/// <param name="Type">The AD type, the byte at <paramref name="Offset"/> + 1.</param>
/// <param name="Data">The bytes after the type byte.</param>
public sealed record AdStructure(int Offset, byte Type, ReadOnlyMemory<byte> Data)
{
    /// <summary>The index after the structure's last byte.</summary>
    public int End => Offset + 2 + Data.Length;
}

/// <summary>What <see cref="AdStructures.Parse"/> found in a run of bytes.</summary>
/// <param name="Structures">The complete structures, in order.</param>
/// <param name="SignificantLength">The offset at which the walk stopped: the end of the last structure, or the offset of a zero length byte or of a truncated structure.</param>
/// <param name="TruncatedAt">The offset of a structure whose length runs past the end of the input; null when there is none.</param>
public sealed record AdParseResult(IReadOnlyList<AdStructure> Structures, int SignificantLength, int? TruncatedAt);

/// <summary>
/// The advertising data and the scan response of one legacy advertisement,
/// from <see cref="AdStructures.SplitJoinedRecord"/>.
/// </summary>
public sealed record SplitRecord(ReadOnlyMemory<byte> AdvertisingData, ReadOnlyMemory<byte> ScanResponse);

/// <summary>
/// Parses the AD structures of advertising data. It has no platform
/// dependency, so a backend that reports raw bytes and the app's decoder use
/// the same code.
/// </summary>
public static class AdStructures
{
    /// <summary>The most bytes a legacy advertising PDU or scan response carries.</summary>
    public const int LegacyLimit = 31;

    public const byte Flags = 0x01;
    public const byte IncompleteServiceUuids128 = 0x06;
    public const byte CompleteServiceUuids128 = 0x07;
    public const byte ShortenedLocalName = 0x08;
    public const byte CompleteLocalName = 0x09;
    public const byte TxPowerLevel = 0x0A;
    public const byte ManufacturerData = 0xFF;

    /// <summary>
    /// Walks the structures from offset 0. A length byte of 0 ends the
    /// significant part, because the bytes after it are zero padding. A
    /// structure whose length runs past the end of the input is not returned,
    /// and the result records its offset in <see cref="AdParseResult.TruncatedAt"/>.
    /// </summary>
    public static AdParseResult Parse(ReadOnlyMemory<byte> bytes)
    {
        var span = bytes.Span;
        var structures = new List<AdStructure>();
        var offset = 0;
        while (offset < span.Length)
        {
            var length = span[offset];
            if (length == 0)
            {
                break;
            }

            var end = offset + 1 + length;
            if (end > span.Length)
            {
                return new AdParseResult(structures, offset, offset);
            }

            structures.Add(new AdStructure(offset, span[offset + 1], bytes[(offset + 2)..end]));
            offset = end;
        }

        return new AdParseResult(structures, offset, null);
    }

    /// <summary>
    /// Splits a record that a platform reports as the advertising data
    /// followed directly by the scan response, as Android does, without
    /// marking where one ends. A boundary can only fall at offset 0 or at the
    /// end of a structure, and each part of a legacy advertisement is at most
    /// <see cref="LegacyLimit"/> bytes. Returns null unless exactly one
    /// boundary meets both conditions, or when the record has a truncated
    /// structure. Call it for a legacy advertisement only, because an extended
    /// one has no such limit.
    /// </summary>
    public static SplitRecord? SplitJoinedRecord(ReadOnlyMemory<byte> bytes)
    {
        var parsed = Parse(bytes);
        if (parsed.TruncatedAt is not null)
        {
            return null;
        }

        var significant = parsed.SignificantLength;
        int? boundary = null;
        foreach (var candidate in parsed.Structures.Select(s => s.End).Prepend(0))
        {
            if (candidate <= LegacyLimit && significant - candidate <= LegacyLimit)
            {
                if (boundary is not null)
                {
                    return null;
                }

                boundary = candidate;
            }
        }

        return boundary is { } b
            ? new SplitRecord(bytes[..b], bytes[b..significant])
            : null;
    }

    /// <summary>
    /// Formats a 128-bit UUID that an AD structure carries in 16
    /// little-endian bytes, as 8-4-4-4-12 upper-case hex.
    /// </summary>
    public static string FormatUuid128(ReadOnlySpan<byte> littleEndian)
    {
        ArgumentOutOfRangeException.ThrowIfNotEqual(littleEndian.Length, 16);

        Span<byte> bigEndian = stackalloc byte[16];
        littleEndian.CopyTo(bigEndian);
        bigEndian.Reverse();
        var hex = Convert.ToHexString(bigEndian);
        return $"{hex[..8]}-{hex[8..12]}-{hex[12..16]}-{hex[16..20]}-{hex[20..]}";
    }

    /// <summary>The company id at the start of manufacturer data, which is little-endian; null when there are fewer than two bytes.</summary>
    public static ushort? CompanyId(ReadOnlySpan<byte> manufacturerData)
        => manufacturerData.Length >= 2 ? (ushort)(manufacturerData[0] | (manufacturerData[1] << 8)) : null;
}
