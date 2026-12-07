// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Protocol;

namespace Zaffre.Advertising;

/// <summary>
/// The short texts the advertisement screens show for one value each. Every
/// function returns null for a value the platform did not report, and the
/// screen then leaves out the row.
/// </summary>
public static class AdvertisementText
{
    /// <summary>"14 s", "2 min 14 s", or "1 h 3 min".</summary>
    public static string Duration(TimeSpan duration)
    {
        var seconds = (long)Math.Max(0, Math.Floor(duration.TotalSeconds));
        return seconds switch
        {
            < 60 => $"{seconds} s",
            < 3600 => $"{seconds / 60} min {seconds % 60} s",
            _ => $"{seconds / 3600} h {seconds / 60 % 60} min",
        };
    }

    /// <summary>Which slots' tokens verify under this app's keys for the device: "High", "Low", "High, low", or "None".</summary>
    public static string RecognizedBy(AdvertisementTrack track) => Slots(track.HighTokenMatches, track.LowTokenMatches);

    /// <summary>"High", "Low", "High, low", or "None", for a pair of slot flags.</summary>
    private static string Slots(bool high, bool low) => (high, low) switch
    {
        (true, true) => "High, low",
        (true, false) => "High",
        (false, true) => "Low",
        _ => "None",
    };

    /// <summary>The model code and the kit's name from <see cref="DeviceModels"/>, or the code alone when it has no name.</summary>
    public static string Model(int model)
    {
        var name = DeviceModels.Name(model);
        return name.Length > 0 ? $"{model}, {name}" : model.ToString(CultureInfo.InvariantCulture);
    }

    /// <summary>The slots the status byte says are pinned: "High", "Low", "High, low", or "None".</summary>
    public static string? SlotsPinned(byte? status)
    {
        if (status is not { } s)
        {
            return null;
        }

        var state = new AdvertisedState { Status = s };
        return Slots(state.HighPinned, state.LowPinned);
    }

    /// <summary>
    /// The serial number the device advertises as its local name, or null
    /// when it advertises none. The scanner shows a device without a name as
    /// <see cref="BlueConnectConstants.AnonymousDeviceName"/>, and puts that
    /// name in front of a serial number.
    /// </summary>
    public static string? Serial(string localName)
    {
        const string product = BlueConnectConstants.AnonymousDeviceName;
        if (string.IsNullOrEmpty(localName) || localName == product)
        {
            return null;
        }

        return localName.StartsWith(product + " ", StringComparison.Ordinal) ? localName[(product.Length + 1)..] : localName;
    }

    /// <summary>"On" when the device advertises a serial number as its local name, which it does in registration mode only, and "Off" otherwise.</summary>
    public static string RegistrationMode(string localName) => Serial(localName) is not null ? "On" : "Off";

    /// <summary>
    /// The PDU type. A platform that reports it gives it directly. Android
    /// reports whether the packet is legacy and connectable, and the type
    /// follows from that and from whether a scan response was received.
    /// </summary>
    public static string? PduType(IAdvertisement advertisement)
    {
        var packet = advertisement.Track.Packet;
        if (packet.PduType is { } reported)
        {
            return reported;
        }

        return packet.IsLegacy switch
        {
            false => "Extended advertising",
            true when advertisement.IsConnectable => "ADV_IND",
            true when packet.ScanResponse is { Length: > 0 } || packet.JoinedRecord is { Length: > AdStructures.LegacyLimit } => "ADV_SCAN_IND",
            true => "ADV_NONCONN_IND",
            null => null,
        };
    }

    /// <summary>The PDU type, with ", legacy" after a legacy type, as the decoded screen shows it.</summary>
    public static string? PduTypeWithKind(IAdvertisement advertisement)
        => PduType(advertisement) is { } pdu
            ? advertisement.Track.Packet.IsLegacy == true ? $"{pdu}, legacy" : pdu
            : null;

    public static string? PhyName(int? phy) => phy switch
    {
        1 => "LE 1M",
        2 => "LE 2M",
        3 => "LE Coded",
        _ => null,
    };

    /// <summary>The primary PHY, and for extended advertising the secondary PHY after it.</summary>
    public static string? Phy(PacketDetails packet)
    {
        if (PhyName(packet.PrimaryPhy) is not { } primary)
        {
            return null;
        }

        return packet.IsLegacy == false && PhyName(packet.SecondaryPhy) is { } secondary
            ? $"{primary}, secondary {secondary}"
            : primary;
    }

    /// <summary>The PDU type, connectable or not, and the PHY, as one line for the scan list.</summary>
    public static string Packet(IAdvertisement advertisement)
    {
        string?[] parts =
        [
            PduType(advertisement),
            advertisement.IsConnectable ? "connectable" : "not connectable",
            PhyName(advertisement.Track.Packet.PrimaryPhy),
        ];
        return string.Join(", ", parts.Where(p => p is not null));
    }

    /// <summary>
    /// The TX power. A TX Power Level field in the advertised bytes or fields
    /// comes first. Otherwise the controller's value, where the platform
    /// reports one or reports that there is none.
    /// </summary>
    public static string? TxPower(IAdvertisement advertisement)
    {
        var packet = advertisement.Track.Packet;
        foreach (var bytes in new[] { packet.AdvertisingData, packet.ScanResponse, packet.JoinedRecord })
        {
            if (bytes is { } b && AdStructures.Parse(b).Structures.FirstOrDefault(s => s.Type == AdStructures.TxPowerLevel && s.Data.Length == 1) is { } field)
            {
                return $"{(sbyte)field.Data.Span[0]} dBm";
            }
        }

        if (packet.Fields?.TxPowerLevel is { } level)
        {
            return $"{level} dBm";
        }

        return packet.TxPower switch
        {
            PacketDetails.TxPowerNotPresent => "None",
            { } dbm => $"{dbm} dBm",
            null => null,
        };
    }

    public static string? Interval(AdvertisementTrack track)
        => track.Interval is { } interval
            ? $"{Math.Round(interval.TotalMilliseconds).ToString("0", CultureInfo.InvariantCulture)} ms"
            : null;

    /// <summary>
    /// The kind of a random address, from the top two bits of its most
    /// significant byte, which is the first byte of the written address: 00
    /// is non-resolvable private, 01 resolvable private, 11 static random,
    /// and 10 reserved. Null when the address cannot be read. The bits of a
    /// public address carry no kind, so only <see cref="AddressType"/> calls
    /// this, and only for an address the platform reports as random.
    /// </summary>
    public static string? RandomKind(string address)
    {
        if (address.Length < 2 || !byte.TryParse(address.AsSpan(0, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var first))
        {
            return null;
        }

        return (first >> 6) switch
        {
            0b00 => "Non-resolvable private",
            0b01 => "Resolvable private",
            0b11 => "Static random",
            _ => "Reserved",
        };
    }

    /// <summary>
    /// "Public" when the platform reports a public address, the kind from
    /// <see cref="RandomKind"/> when it reports a random one, and null when
    /// it reports no address type or the random address cannot be read.
    /// </summary>
    public static string? AddressType(BleAddressType? type, string address) => type switch
    {
        BleAddressType.Public => "Public",
        BleAddressType.Random => RandomKind(address),
        _ => null,
    };

    /// <summary>Bytes as two-digit hex separated by spaces.</summary>
    public static string Hex(ReadOnlySpan<byte> bytes) => Convert.ToHexString(bytes) is var hex && hex.Length > 0
        ? string.Join(' ', Enumerable.Range(0, bytes.Length).Select(i => hex.Substring(2 * i, 2)))
        : string.Empty;

    /// <summary>"byte 7" for one byte, and for more the word "bytes" with the offsets of the first and the last, joined by an en-dash.</summary>
    public static string Bytes(int first, int count)
        => count == 1 ? $"byte {first}" : $"bytes {first}–{first + count - 1}";
}
