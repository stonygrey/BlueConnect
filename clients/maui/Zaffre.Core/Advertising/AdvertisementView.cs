// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;

using StonyGrey.BlueConnect.Abstractions;

namespace Zaffre.Advertising;

/// <summary>One row of a two-column list: a label, a value, and an optional second line under the value.</summary>
public sealed record InfoRow(string Label, string Value, string? Detail = null, bool IsMono = false);

/// <summary>A section of decoded fields: the advertising data, the scan response, the two as one record, or the fields a platform parsed.</summary>
/// <param name="Size">The text at the right of the header, such as "25 of 31 bytes"; null for parsed fields.</param>
public sealed record DataSection(string Title, string? Size, IReadOnlyList<FieldCard> Cards);

/// <summary>One AD structure, or one field a platform parsed.</summary>
/// <param name="Location">The AD type and the offsets of the structure's bytes, from <see cref="AdvertisementText.Bytes"/>; null for a field without bytes.</param>
public sealed record FieldCard(string Title, string? Location, IReadOnlyList<CardPart> Parts);

/// <summary>A part of a <see cref="FieldCard"/>. The screen draws each kind in its own way.</summary>
public abstract record CardPart;

/// <summary>The value of a field, on its own line.</summary>
public sealed record ValuePart(string Text, bool IsMono) : CardPart;

/// <summary>A line under a value, such as a flag bit that is set. <paramref name="IsCheck"/> draws a check mark in front of it.</summary>
public sealed record LinePart(string Text, bool IsCheck = false) : CardPart;

/// <summary>A labelled part of manufacturer data, such as the company id, with its value.</summary>
public sealed record SubFieldPart(string Label, string? Location, string Value, bool IsMono) : CardPart;

/// <summary>The status byte: its value, its eight bits, and what each group of bits says.</summary>
public sealed record StatusPart(byte Status, string? Location, IReadOnlyList<InfoRow> Meaning) : CardPart;

/// <summary>An identity token: its nonce and tag, and whether this app's key verifies it. <paramref name="Verdict"/> is "Match" or "No match".</summary>
public sealed record TokenPart(string Label, string? Location, string Nonce, string Tag, string Verdict, bool Matches) : CardPart;

/// <summary>What a byte of the raw grid is part of. The screen gives each role a colour.</summary>
public enum ByteRole
{
    LengthAndType,
    Flags,
    CompanyId,
    Status,
    FormatVersion,
    LowToken,
    HighToken,
    ServiceUuid,
    LocalName,
    Other,
    Unused,
}

/// <summary>One cell of the raw grid. An unused cell has no hex.</summary>
public sealed record RawCell(int Offset, string Hex, ByteRole Role);

/// <summary>One row of eight cells, with the offset of its first.</summary>
public sealed record RawRow(int Offset, IReadOnlyList<RawCell> Cells);

/// <summary>One line of the legend under the grid: the offsets of a role's bytes, and what they are.</summary>
public sealed record LegendEntry(ByteRole Role, string Offsets, string Label);

/// <summary>One section of the raw screen.</summary>
public sealed record RawSection(string Title, string Size, IReadOnlyList<RawRow> Rows, IReadOnlyList<LegendEntry> Legend);

/// <summary>
/// Everything the scan list's expanded row and the two advertisement screens
/// show for one advertisement, built by <see cref="AdvertisementView.Build"/>.
/// </summary>
public sealed record AdvertisementPage(
    IReadOnlyList<InfoRow> Summary,
    IReadOnlyList<InfoRow> Reception,
    IReadOnlyList<InfoRow> Identity,
    IReadOnlyList<DataSection> Sections,
    IReadOnlyList<RawSection> RawSections,
    string ShareText)
{
    public static readonly AdvertisementPage Empty = new([], [], [], [], [], string.Empty);

    /// <summary>True when the platform reported the advertised bytes, so the Raw screen has something to show.</summary>
    public bool HasRaw => RawSections.Count > 0;
}

/// <summary>
/// Builds an <see cref="AdvertisementPage"/> from an advertisement. It is a
/// pure function of the advertisement and the time, and it
/// leaves out each row the platform did not report.
/// </summary>
public static class AdvertisementView
{
    public static AdvertisementPage Build(IAdvertisement advertisement, DateTimeOffset now)
    {
        ArgumentNullException.ThrowIfNull(advertisement);

        var raw = RawSections(advertisement.Track.Packet);
        return new AdvertisementPage(
            Summary(advertisement, now),
            Reception(advertisement, now),
            Identity(advertisement, now),
            Sections(advertisement),
            raw,
            ShareText(advertisement.Track.Packet));
    }

    /// <summary>The rows of the scan list's expanded row.</summary>
    public static IReadOnlyList<InfoRow> Summary(IAdvertisement advertisement, DateTimeOffset now)
    {
        var track = advertisement.Track;
        var packet = track.Packet;
        var tracked = track.PacketCount > 0;
        var rows = new List<InfoRow>();

        var noun = packet.PlatformIdIsAddress ? "Address" : "Identifier";
        rows.Add(new InfoRow(noun, advertisement.PlatformId, IsMono: true));
        if (packet.PlatformIdIsAddress && AdvertisementText.AddressType(packet.AddressType, advertisement.PlatformId) is { } type)
        {
            rows.Add(new InfoRow("Address type", type));
        }

        if (tracked)
        {
            rows.Add(new InfoRow($"{noun} age", AdvertisementText.Duration(now - track.AddressSince)));
        }

        if (tracked)
        {
            rows.Add(new InfoRow("Recognized by", AdvertisementText.RecognizedBy(track)));
        }

        if (track.Status is not null)
        {
            rows.Add(new InfoRow("Model", AdvertisementText.Model(advertisement.Model)));
            rows.Add(new InfoRow("Slots pinned", AdvertisementText.SlotsPinned(track.Status)!));
        }

        rows.Add(new InfoRow("Registration mode", AdvertisementText.RegistrationMode(advertisement.LocalName)));
        rows.Add(new InfoRow("Packet", AdvertisementText.Packet(advertisement)));
        if (AdvertisementText.Interval(track) is { } interval)
        {
            rows.Add(new InfoRow("Interval", interval));
        }

        rows.Add(new InfoRow("RSSI", Rssi(advertisement.Rssi)));
        return rows;
    }

    /// <summary>"-56 dBm (-71 to -49)": the latest RSSI, then the lowest and the highest.</summary>
    private static string Rssi(Rssi rssi) => $"{rssi.ValueDbm} dBm ({rssi.MinDbm} to {rssi.MaxDbm})";

    /// <summary>The Reception section of the decoded screen.</summary>
    public static IReadOnlyList<InfoRow> Reception(IAdvertisement advertisement, DateTimeOffset now)
    {
        var track = advertisement.Track;
        var rows = new List<InfoRow> { new("RSSI", Rssi(advertisement.Rssi)) };

        if (AdvertisementText.Interval(track) is { } interval)
        {
            rows.Add(new InfoRow("Interval", interval));
        }

        if (track.PacketCount > 0)
        {
            rows.Add(new InfoRow("Packets",
                $"{track.PacketCount.ToString("N0", CultureInfo.InvariantCulture)} in {AdvertisementText.Duration(now - track.FirstSeen)}"));
        }

        var since = Math.Max(0, (now - advertisement.Timestamp).TotalSeconds);
        rows.Add(new InfoRow("Last packet", $"{since.ToString("0.0", CultureInfo.InvariantCulture)} s"));

        if (AdvertisementText.PduTypeWithKind(advertisement) is { } pdu)
        {
            rows.Add(new InfoRow("PDU type", pdu));
        }

        rows.Add(new InfoRow("Connectable", advertisement.IsConnectable ? "Yes" : "No"));
        if (AdvertisementText.Phy(track.Packet) is { } phy)
        {
            rows.Add(new InfoRow("PHY", phy));
        }

        if (AdvertisementText.TxPower(advertisement) is { } txPower)
        {
            rows.Add(new InfoRow("TX power", txPower));
        }

        return rows;
    }

    /// <summary>The Identity section of the decoded screen.</summary>
    public static IReadOnlyList<InfoRow> Identity(IAdvertisement advertisement, DateTimeOffset now)
    {
        var track = advertisement.Track;
        var packet = track.Packet;
        var rows = new List<InfoRow> { new("Device id", advertisement.Id, IsMono: true) };

        if (track.PacketCount > 0)
        {
            rows.Add(new InfoRow("Recognized by", AdvertisementText.RecognizedBy(track)));
        }

        var noun = packet.PlatformIdIsAddress ? "Address" : "Identifier";
        rows.Add(new InfoRow(noun, advertisement.PlatformId, IsMono: true));
        if (packet.PlatformIdIsAddress && AdvertisementText.AddressType(packet.AddressType, advertisement.PlatformId) is { } type)
        {
            rows.Add(new InfoRow("Address type", type));
        }

        if (track.PacketCount > 0)
        {
            rows.Add(new InfoRow($"{noun} age", AdvertisementText.Duration(now - track.AddressSince)));
            rows.Add(new InfoRow(packet.PlatformIdIsAddress ? "Addresses seen" : "Identifiers seen", track.AddressesSeen.ToString(CultureInfo.InvariantCulture)));
        }

        return rows;
    }

    /// <summary>The decoded sections: one for each part of the advertisement the platform reported.</summary>
    public static IReadOnlyList<DataSection> Sections(IAdvertisement advertisement)
    {
        var track = advertisement.Track;
        var packet = track.Packet;
        var sections = new List<DataSection>();
        if (packet.AdvertisingData is { } data)
        {
            sections.Add(new DataSection("Advertising data", $"{data.Length} of {AdStructures.LegacyLimit} bytes", Cards(data, track)));
        }

        if (packet.ScanResponse is { } response)
        {
            sections.Add(new DataSection("Scan response", $"{response.Length} of {AdStructures.LegacyLimit} bytes", Cards(response, track)));
        }

        if (packet.JoinedRecord is { } joined)
        {
            sections.Add(new DataSection("Advertising data and scan response", $"{joined.Length} bytes", Cards(joined, track)));
        }

        if (sections.Count == 0 && packet.Fields is { } fields)
        {
            sections.Add(new DataSection("Advertised fields", null, Cards(fields, track)));
        }

        return sections;
    }

    private static List<FieldCard> Cards(ReadOnlyMemory<byte> bytes, AdvertisementTrack track)
    {
        var parsed = AdStructures.Parse(bytes);
        var cards = parsed.Structures.Select(s => Card(s, track)).ToList();
        if (parsed.TruncatedAt is { } at)
        {
            cards.Add(new FieldCard("Truncated field", AdvertisementText.Bytes(at, bytes.Length - at),
                [new ValuePart(AdvertisementText.Hex(bytes.Span[at..]), IsMono: true)]));
        }

        return cards;
    }

    private static FieldCard Card(AdStructure structure, AdvertisementTrack track)
    {
        var location = $"type 0x{structure.Type:X2}, {AdvertisementText.Bytes(structure.Offset, structure.End - structure.Offset)}";
        var data = structure.Data.Span;
        var dataStart = structure.Offset + 2;
        return structure.Type switch
        {
            AdStructures.Flags when data.Length == 1 => new FieldCard("Flags", location, FlagParts(data[0])),
            AdStructures.ManufacturerData => new FieldCard("Manufacturer data", location, ManufacturerParts(data, dataStart, track)),
            AdStructures.IncompleteServiceUuids128 or AdStructures.CompleteServiceUuids128 => new FieldCard(
                structure.Type == AdStructures.CompleteServiceUuids128 ? "128-bit service UUIDs" : "128-bit service UUIDs, incomplete list",
                location, UuidParts(data)),
            AdStructures.ShortenedLocalName or AdStructures.CompleteLocalName => new FieldCard(
                structure.Type == AdStructures.CompleteLocalName ? "Complete local name" : "Shortened local name",
                location, [new ValuePart(System.Text.Encoding.UTF8.GetString(data), IsMono: false)]),
            AdStructures.TxPowerLevel when data.Length == 1 => new FieldCard("TX power level", location,
                [new ValuePart($"{(sbyte)data[0]} dBm", IsMono: false)]),
            _ => new FieldCard($"Type 0x{structure.Type:X2}", location, [new ValuePart(AdvertisementText.Hex(data), IsMono: true)]),
        };
    }

    private static List<FieldCard> Cards(AdvertisedFields fields, AdvertisementTrack track)
    {
        var cards = new List<FieldCard>();
        if (fields.ManufacturerData is { } manufacturer)
        {
            cards.Add(new FieldCard("Manufacturer data", null, ManufacturerParts(manufacturer.Span, null, track)));
        }

        if (fields.ServiceUuids is { Count: > 0 } uuids)
        {
            cards.Add(new FieldCard("Service UUIDs", null, [.. uuids.Select(uuid => new ValuePart(uuid, IsMono: true))]));
        }

        if (!string.IsNullOrEmpty(fields.LocalName))
        {
            cards.Add(new FieldCard("Local name", null, [new ValuePart(fields.LocalName, IsMono: false)]));
        }

        if (fields.TxPowerLevel is { } level)
        {
            cards.Add(new FieldCard("TX power level", null, [new ValuePart($"{level} dBm", IsMono: false)]));
        }

        return cards;
    }

    private static readonly string[] FlagBits =
    [
        "LE Limited Discoverable",
        "LE General Discoverable",
        "BR/EDR not supported",
        "LE and BR/EDR controller",
        "LE and BR/EDR host",
    ];

    private static List<CardPart> FlagParts(byte flags)
    {
        var parts = new List<CardPart> { new ValuePart($"0x{flags:X2}", IsMono: true) };
        for (var bit = 0; bit < FlagBits.Length; bit++)
        {
            if ((flags & (1 << bit)) != 0)
            {
                parts.Add(new LinePart($"Bit {bit}: {FlagBits[bit]}"));
            }
        }

        return parts;
    }

    private static List<CardPart> UuidParts(ReadOnlySpan<byte> data)
    {
        var parts = new List<CardPart>();
        var offset = 0;
        for (; offset + 16 <= data.Length; offset += 16)
        {
            parts.Add(new ValuePart(AdStructures.FormatUuid128(data.Slice(offset, 16)), IsMono: true));
        }

        if (offset < data.Length)
        {
            parts.Add(new ValuePart(AdvertisementText.Hex(data[offset..]), IsMono: true));
        }

        return parts;
    }

    /// <summary>Length of the BlueConnect manufacturer data: company id 2, status 1, version 1, and two tokens.</summary>
    private const int ManufacturerDataLength = 2 + 2 + 2 * BlueConnectConstants.IdentityTokenLength;

    /// <summary>
    /// The parts of manufacturer data. <paramref name="start"/> is the offset
    /// of the company id in the section's bytes, or null for a platform that
    /// reports no offsets. Data of another company or of another length is
    /// shown as the company id and hex.
    /// </summary>
    private static List<CardPart> ManufacturerParts(ReadOnlySpan<byte> data, int? start, AdvertisementTrack track)
    {
        string? At(int offset, int count) => start is { } s ? AdvertisementText.Bytes(s + offset, count) : null;

        if (AdStructures.CompanyId(data) is not { } company)
        {
            return [new ValuePart(AdvertisementText.Hex(data), IsMono: true)];
        }

        var parts = new List<CardPart>
        {
            new SubFieldPart("Company id", At(0, 2), $"0x{company:X4}", IsMono: true),
        };

        if (company != BlueConnectConstants.ManufacturerCompanyId || data.Length != ManufacturerDataLength)
        {
            if (data.Length > 2)
            {
                parts.Add(new SubFieldPart("Data", At(2, data.Length - 2), AdvertisementText.Hex(data[2..]), IsMono: true));
            }

            return parts;
        }

        var state = AdvertisedState.Parse(data[2..])!.Value;
        parts.Add(new StatusPart(state.Status, At(2, 1),
        [
            new InfoRow("Bits 7–5", $"Model {AdvertisementText.Model(state.Model)}"),
            new InfoRow("Bits 4–2", $"Reserved, {state.Reserved}"),
            new InfoRow("Bit 1", state.HighPinned ? "High pinned" : "High empty"),
            new InfoRow("Bit 0", state.LowPinned ? "Low pinned" : "Low empty"),
        ]));
        parts.Add(new SubFieldPart("Format version", At(3, 1), state.FormatVersion?.ToString(CultureInfo.InvariantCulture) ?? string.Empty, IsMono: false));

        const int token = BlueConnectConstants.IdentityTokenLength;
        const int nonce = BlueConnectConstants.IdentityTokenNonceLength;
        foreach (var (slot, label, matches) in new[]
                 {
                     (0, "Low", track.LowTokenMatches),
                     (1, "High", track.HighTokenMatches),
                 })
        {
            var offset = 4 + slot * token;
            var bytes = data.Slice(offset, token);
            parts.Add(new TokenPart($"{label}-slot token", At(offset, token),
                AdvertisementText.Hex(bytes[..nonce]), AdvertisementText.Hex(bytes[nonce..]), matches ? "Match" : "No match", matches));
        }

        return parts;
    }

    /// <summary>The raw sections: one for each part of the advertisement whose bytes the platform reported.</summary>
    public static IReadOnlyList<RawSection> RawSections(PacketDetails packet)
    {
        var sections = new List<RawSection>();
        if (packet.AdvertisingData is { } data)
        {
            sections.Add(Raw("Advertising data", data, padded: true));
        }

        if (packet.ScanResponse is { } response)
        {
            sections.Add(Raw("Scan response", response, padded: true));
        }

        if (packet.JoinedRecord is { } joined)
        {
            sections.Add(Raw("Advertising data and scan response", joined, padded: false));
        }

        return sections;
    }

    /// <summary>
    /// The text that Copy as hex and Share give, one line for each section:
    /// "Advertising data (25 bytes): 02 01 06 ...".
    /// </summary>
    public static string ShareText(PacketDetails packet)
    {
        var lines = new List<string>();
        void Add(string title, ReadOnlyMemory<byte>? bytes)
        {
            if (bytes is { } b)
            {
                lines.Add($"{title} ({b.Length} bytes): {AdvertisementText.Hex(b.Span)}");
            }
        }

        Add("Advertising data", packet.AdvertisingData);
        Add("Scan response", packet.ScanResponse);
        Add("Advertising data and scan response", packet.JoinedRecord);
        return string.Join('\n', lines);
    }

    private const int BytesPerRow = 8;

    private static RawSection Raw(string title, ReadOnlyMemory<byte> bytes, bool padded)
    {
        var (roles, labels) = Roles(bytes);
        var length = padded ? Math.Max(bytes.Length, AdStructures.LegacyLimit) : bytes.Length;
        var cells = Enumerable.Range(0, length)
            .Select(i => i < bytes.Length
                ? new RawCell(i, bytes.Span[i].ToString("X2", CultureInfo.InvariantCulture), roles[i])
                : new RawCell(i, string.Empty, ByteRole.Unused))
            .ToList();
        var rows = cells.Chunk(BytesPerRow).Select(chunk => new RawRow(chunk[0].Offset, chunk)).ToList();

        // The legend lists the length and type bytes first, then each other
        // role in the order its bytes first appear, then the unused cells.
        var legend = cells
            .GroupBy(c => (c.Role, Label: c.Role == ByteRole.Unused ? "Unused" : labels[c.Offset]))
            .OrderBy(g => g.Key.Role switch { ByteRole.LengthAndType => 0, ByteRole.Unused => 2, _ => 1 })
            .ThenBy(g => g.First().Offset)
            .Select(g => new LegendEntry(g.Key.Role, Ranges(g.Select(c => c.Offset)), g.Key.Label))
            .ToList();

        var size = padded ? $"{bytes.Length} of {AdStructures.LegacyLimit} bytes" : $"{bytes.Length} bytes";
        return new RawSection(title, size, rows, legend);
    }

    /// <summary>The role and the legend label of each byte.</summary>
    private static (ByteRole[] Roles, string[] Labels) Roles(ReadOnlyMemory<byte> bytes)
    {
        var roles = new ByteRole[bytes.Length];
        var labels = new string[bytes.Length];
        void Mark(int from, int count, ByteRole role, string label)
        {
            for (var i = from; i < from + count && i < roles.Length; i++)
            {
                roles[i] = role;
                labels[i] = label;
            }
        }

        var parsed = AdStructures.Parse(bytes);
        foreach (var s in parsed.Structures)
        {
            Mark(s.Offset, 2, ByteRole.LengthAndType, "Length and type");
            var start = s.Offset + 2;
            var other = $"Type 0x{s.Type:X2}";
            switch (s.Type)
            {
                case AdStructures.Flags:
                    Mark(start, s.Data.Length, ByteRole.Flags, "Flags");
                    break;
                case AdStructures.ManufacturerData:
                    Mark(start, s.Data.Length, ByteRole.Other, other);
                    Mark(start, Math.Min(2, s.Data.Length), ByteRole.CompanyId, "Company id");
                    if (s.Data.Length == ManufacturerDataLength && AdStructures.CompanyId(s.Data.Span) == BlueConnectConstants.ManufacturerCompanyId)
                    {
                        Mark(start + 2, 1, ByteRole.Status, "Status");
                        Mark(start + 3, 1, ByteRole.FormatVersion, "Format version");
                        Mark(start + 4, 8, ByteRole.LowToken, "Low token");
                        Mark(start + 12, 8, ByteRole.HighToken, "High token");
                    }

                    break;
                case AdStructures.IncompleteServiceUuids128 or AdStructures.CompleteServiceUuids128:
                    Mark(start, s.Data.Length, ByteRole.ServiceUuid, "Service UUID");
                    break;
                case AdStructures.ShortenedLocalName or AdStructures.CompleteLocalName:
                    Mark(start, s.Data.Length, ByteRole.LocalName, "Local name");
                    break;
                default:
                    Mark(start, s.Data.Length, ByteRole.Other, other);
                    break;
            }
        }

        if (parsed.TruncatedAt is { } at)
        {
            Mark(at, bytes.Length - at, ByteRole.Other, "Truncated");
        }

        return (roles, labels);
    }

    /// <summary>Offsets as runs separated by commas. A run of more than one offset is its first and last, joined by an en-dash.</summary>
    private static string Ranges(IEnumerable<int> offsets)
    {
        var runs = new List<string>();
        int? first = null, last = null;
        foreach (var offset in offsets.Order())
        {
            if (last is { } l && offset == l + 1)
            {
                last = offset;
                continue;
            }

            if (first is { } f)
            {
                runs.Add(f == last ? $"{f}" : $"{f}–{last}");
            }

            first = last = offset;
        }

        if (first is { } fl)
        {
            runs.Add(fl == last ? $"{fl}" : $"{fl}–{last}");
        }

        return string.Join(", ", runs);
    }
}
