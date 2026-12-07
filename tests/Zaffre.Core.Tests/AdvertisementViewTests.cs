// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Advertising;

namespace Zaffre.Core.Tests;

public class AdvertisementViewTests
{
    /// <summary>
    /// Kit 7030's advertising data: flags 0x06, then the manufacturer data,
    /// which is <see cref="CompanyIdBytes"/>, status 0x22, format version 1, and the two tokens.
    /// </summary>
    private static readonly byte[] AdvertisingData =
        [0x02, 0x01, 0x06, 0x15, 0xFF, .. CompanyIdBytes, .. Convert.FromHexString("2201" + "9C4E07D251A83FE6" + "0B77C15D28E4901A")];

    /// <summary>The scan response in registration mode: the link service UUID, then the name "7030".</summary>
    private static readonly byte[] ScanResponse = [0x11, 0x07, .. ServiceUuidBytes, .. Convert.FromHexString("050937303330")];

    private static readonly DateTimeOffset Now = new(2026, 12, 2, 12, 0, 0, TimeSpan.Zero);

    /// <summary>Verifies the expanded row of the scan list for a device the app is registered with in the high slot.</summary>
    [Fact]
    public void TheSummaryHasTheRowsOfTheDesign()
    {
        // Arrange
        var advertisement = Android();

        // Act
        var rows = AdvertisementView.Summary(advertisement, Now);

        // Assert
        Assert.Equal(
        [
            ("Address", "5C:3A:91:E2:0B:47", null),
            ("Address type", "Resolvable private", null),
            ("Address age", "2 min 14 s", null),
            ("Recognized by", "High", null),
            ("Model", ModelOneText, null),
            ("Slots pinned", "High", null),
            ("Registration mode", "On", null),
            ("Packet", "ADV_IND, connectable, LE 1M", null),
            ("Interval", "105 ms", null),
            ("RSSI", "-56 dBm (-71 to -49)", null),
        ], rows.Select(r => (r.Label, r.Value, r.Detail)));
    }

    /// <summary>Verifies the Reception and Identity sections of the decoded screen.</summary>
    [Fact]
    public void TheDecodedScreenHasReceptionAndIdentity()
    {
        // Arrange
        var advertisement = Android();

        // Act
        var page = AdvertisementView.Build(advertisement, Now);

        // Assert
        Assert.Equal(
        [
            ("RSSI", "-56 dBm (-71 to -49)"),
            ("Interval", "105 ms"),
            ("Packets", "1,284 in 2 min 14 s"),
            ("Last packet", "0.1 s"),
            ("PDU type", "ADV_IND, legacy"),
            ("Connectable", "Yes"),
            ("PHY", "LE 1M"),
            ("TX power", "None"),
        ], page.Reception.Select(r => (r.Label, r.Value)));
        Assert.All(page.Reception, r => Assert.Null(r.Detail));
        Assert.Equal(
        [
            ("Device id", "AEFFF50F7461F6BC", null),
            ("Recognized by", "High", null),
            ("Address", "5C:3A:91:E2:0B:47", null),
            ("Address type", "Resolvable private", null),
            ("Address age", "2 min 14 s", null),
            ("Addresses seen", "4", null),
        ], page.Identity.Select(r => (r.Label, r.Value, r.Detail)));
    }

    /// <summary>Verifies the cards of the advertising data: the flags, and the manufacturer data with its sub-fields and token verdicts.</summary>
    [Fact]
    public void TheAdvertisingDataIsDecoded()
    {
        // Act
        var section = AdvertisementView.Build(Android(), Now).Sections[0];

        // Assert
        Assert.Equal(("Advertising data", "25 of 31 bytes"), (section.Title, section.Size));
        var flags = section.Cards[0];
        Assert.Equal(("Flags", "type 0x01, bytes 0–2"), (flags.Title, flags.Location));
        Assert.Equal(["0x06", "Bit 1: LE General Discoverable", "Bit 2: BR/EDR not supported"], flags.Parts.Select(Text));

        var manufacturer = section.Cards[1];
        Assert.Equal(("Manufacturer data", "type 0xFF, bytes 3–24"), (manufacturer.Title, manufacturer.Location));
        var company = Assert.IsType<SubFieldPart>(manufacturer.Parts[0]);
        Assert.Equal(("bytes 5–6", $"0x{BlueConnectConstants.ManufacturerCompanyId:X4}"), (company.Location, company.Value));
        var status = Assert.IsType<StatusPart>(manufacturer.Parts[1]);
        Assert.Equal(((byte)0x22, "byte 7"), (status.Status, status.Location));
        Assert.Equal([$"Model {ModelOneText}", "Reserved, 0", "High pinned", "Low empty"], status.Meaning.Select(r => r.Value));
        var version = Assert.IsType<SubFieldPart>(manufacturer.Parts[2]);
        Assert.Equal(("byte 8", "1"), (version.Location, version.Value));
        var low = Assert.IsType<TokenPart>(manufacturer.Parts[3]);
        Assert.Equal(("bytes 9–16", "9C 4E 07 D2", "51 A8 3F E6", "No match", false),
            (low.Location, low.Nonce, low.Tag, low.Verdict, low.Matches));
        var high = Assert.IsType<TokenPart>(manufacturer.Parts[4]);
        Assert.Equal(("bytes 17–24", "Match", true), (high.Location, high.Verdict, high.Matches));
    }

    /// <summary>Verifies the scan response's cards: the UUID and the serial number, each without a line under it.</summary>
    [Fact]
    public void TheScanResponseIsDecoded()
    {
        // Act
        var section = AdvertisementView.Build(Android(), Now).Sections[1];

        // Assert
        Assert.Equal(("Scan response", "24 of 31 bytes"), (section.Title, section.Size));
        Assert.Equal(("128-bit service UUIDs", "type 0x07, bytes 0–17"), (section.Cards[0].Title, section.Cards[0].Location));
        Assert.Equal([BlueConnectConstants.LinkServiceUuid], section.Cards[0].Parts.Select(Text));
        Assert.Equal(("Complete local name", "type 0x09, bytes 18–23"), (section.Cards[1].Title, section.Cards[1].Location));
        Assert.Equal(["7030"], section.Cards[1].Parts.Select(Text));
    }

    /// <summary>Verifies that a pinned slot whose token no key verifies shows "No match".</summary>
    [Fact]
    public void APinnedSlotWithoutAMatchSaysSo()
    {
        // Arrange
        var advertisement = Android() with { Track = Android().Track with { HighTokenMatches = false } };

        // Act
        var manufacturer = AdvertisementView.Build(advertisement, Now).Sections[0].Cards[1];

        // Assert
        Assert.Equal("No match", Assert.IsType<TokenPart>(manufacturer.Parts[4]).Verdict);
    }

    /// <summary>Verifies the raw grid and legend of the advertising data, as the design lays them out.</summary>
    [Fact]
    public void TheRawAdvertisingDataHasItsLegend()
    {
        // Act
        var section = AdvertisementView.Build(Android(), Now).RawSections[0];

        // Assert
        Assert.Equal(("Advertising data", "25 of 31 bytes"), (section.Title, section.Size));
        Assert.Equal([0, 8, 16, 24], section.Rows.Select(r => r.Offset));
        Assert.Equal(31, section.Rows.Sum(r => r.Cells.Count));
        Assert.Equal(("02", ByteRole.LengthAndType), (section.Rows[0].Cells[0].Hex, section.Rows[0].Cells[0].Role));
        Assert.Equal(("", ByteRole.Unused), (section.Rows[3].Cells[1].Hex, section.Rows[3].Cells[1].Role));
        Assert.Equal(
        [
            ("0–1, 3–4", "Length and type"),
            ("2", "Flags"),
            ("5–6", "Company id"),
            ("7", "Status"),
            ("8", "Format version"),
            ("9–16", "Low token"),
            ("17–24", "High token"),
            ("25–30", "Unused"),
        ], section.Legend.Select(e => (e.Offsets, e.Label)));
    }

    /// <summary>Verifies the raw legend of the scan response in registration mode.</summary>
    [Fact]
    public void TheRawScanResponseHasItsLegend()
    {
        // Act
        var section = AdvertisementView.Build(Android(), Now).RawSections[1];

        // Assert
        Assert.Equal(
        [
            ("0–1, 18–19", "Length and type"),
            ("2–17", "Service UUID"),
            ("20–23", "Local name"),
            ("24–30", "Unused"),
        ], section.Legend.Select(e => (e.Offsets, e.Label)));
    }

    /// <summary>Verifies that a record that could not be split is one section, with no unused cells, and that the share text has one line.</summary>
    [Fact]
    public void AJoinedRecordIsOneSection()
    {
        // Arrange
        var advertisement = Android() with
        {
            Track = Android().Track with { Packet = new PacketDetails { JoinedRecord = AdvertisingData, IsLegacy = true, PlatformIdIsAddress = true } },
        };

        // Act
        var page = AdvertisementView.Build(advertisement, Now);

        // Assert
        var section = Assert.Single(page.Sections);
        Assert.Equal(("Advertising data and scan response", "25 bytes"), (section.Title, section.Size));
        var raw = Assert.Single(page.RawSections);
        Assert.Equal(25, raw.Rows.Sum(r => r.Cells.Count));
        Assert.DoesNotContain(raw.Legend, e => e.Role == ByteRole.Unused);
        Assert.StartsWith("Advertising data and scan response (25 bytes): 02 01 06 15 FF", page.ShareText);
    }

    /// <summary>Verifies the share text for the two parts.</summary>
    [Fact]
    public void TheShareTextHasALineForEachPart()
    {
        // Act
        var text = AdvertisementView.Build(Android(), Now).ShareText;

        // Assert
        var lines = text.Split('\n');
        Assert.Equal(2, lines.Length);
        Assert.StartsWith($"Advertising data (25 bytes): 02 01 06 15 FF {SpacedHex(CompanyIdBytes)} 22 01 9C", lines[0]);
        Assert.StartsWith($"Scan response (24 bytes): 11 07 {SpacedHex(ServiceUuidBytes[..2])}", lines[1]);
    }

    /// <summary>
    /// Verifies that an advertisement from a platform without bytes or an
    /// address shows an identifier, one section of parsed fields, and no raw
    /// screen.
    /// </summary>
    [Fact]
    public void ParsedFieldsHaveNoRawScreen()
    {
        // Arrange
        byte[] manufacturer = [.. CompanyIdBytes, .. AdvertisingData[7..]];
        var fields = new AdvertisedFields("7030", manufacturer, [BlueConnectConstants.LinkServiceUuid]);
        var advertisement = Android() with
        {
            PlatformId = "6F1C0E7A-2B4D-4C1A-9E55-0A1B2C3D4E5F",
            Track = Android().Track with { Packet = new PacketDetails { Fields = fields } },
        };

        // Act
        var page = AdvertisementView.Build(advertisement, Now);

        // Assert
        Assert.False(page.HasRaw);
        Assert.Equal(
            [("Identifier", "6F1C0E7A-2B4D-4C1A-9E55-0A1B2C3D4E5F", null), ("Identifier age", "2 min 14 s", null)],
            page.Summary.Take(2).Select(r => (r.Label, r.Value, r.Detail)));
        Assert.DoesNotContain(page.Summary, r => r.Label == "Address type");
        Assert.Equal("connectable", page.Summary.Single(r => r.Label == "Packet").Value);
        Assert.Equal(["Identifier", "Identifier age", "Identifiers seen"], page.Identity.Select(r => r.Label).Where(l => l.StartsWith("Identifier", StringComparison.Ordinal)));
        Assert.DoesNotContain(page.Identity, r => r.Label == "Address type");
        Assert.DoesNotContain(page.Reception, r => r.Label is "PDU type" or "PHY" or "TX power");
        var section = Assert.Single(page.Sections);
        Assert.Equal(("Advertised fields", (string?)null), (section.Title, section.Size));
        Assert.Equal(["Manufacturer data", "Service UUIDs", "Local name"], section.Cards.Select(c => c.Title));
        Assert.All(section.Cards, c => Assert.Null(c.Location));
        Assert.Equal("Match", Assert.IsType<TokenPart>(section.Cards[0].Parts[4]).Verdict);
    }

    /// <summary>Verifies the PDU type Android's flags give, and the type a platform reports directly.</summary>
    [Fact]
    public void ThePduTypeFollowsFromWhatThePlatformReports()
    {
        // Arrange
        var connectable = Android();
        var scannable = connectable with { IsConnectable = false };
        var nonConnectable = scannable with { Track = scannable.Track with { Packet = scannable.Track.Packet with { ScanResponse = null } } };
        var extended = connectable with { Track = connectable.Track with { Packet = connectable.Track.Packet with { IsLegacy = false, SecondaryPhy = 2 } } };
        var reported = connectable with { Track = connectable.Track with { Packet = new PacketDetails { PduType = "ADV_DIRECT_IND" } } };

        // Act and assert
        Assert.Equal("ADV_IND", AdvertisementText.PduType(connectable));
        Assert.Equal("ADV_SCAN_IND", AdvertisementText.PduType(scannable));
        Assert.Equal("ADV_NONCONN_IND", AdvertisementText.PduType(nonConnectable));
        Assert.Equal("Extended advertising", AdvertisementText.PduTypeWithKind(extended));
        Assert.Equal("LE 1M, secondary LE 2M", AdvertisementText.Phy(extended.Track.Packet));
        Assert.Equal("ADV_DIRECT_IND", AdvertisementText.PduType(reported));
    }

    /// <summary>Verifies that a TX Power Level field in the bytes comes before the controller's value.</summary>
    [Fact]
    public void TheTxPowerFieldComesFirst()
    {
        // Arrange
        var withField = Android() with
        {
            Track = Android().Track with { Packet = Android().Track.Packet with { ScanResponse = new byte[] { 0x02, 0x0A, 0xF8 } } },
        };
        var reported = Android() with { Track = Android().Track with { Packet = Android().Track.Packet with { TxPower = 4 } } };

        // Act and assert
        Assert.Equal("-8 dBm", AdvertisementText.TxPower(withField));
        Assert.Equal("4 dBm", AdvertisementText.TxPower(reported));
        Assert.Equal("None", AdvertisementText.TxPower(Android()));
    }

    /// <summary>Verifies the kinds of random address, which are in the top two bits of the first byte of the written address.</summary>
    [Theory]
    [InlineData("1C:00:00:00:00:00", "Non-resolvable private")]
    [InlineData("5C:00:00:00:00:00", "Resolvable private")]
    [InlineData("9C:00:00:00:00:00", "Reserved")]
    [InlineData("DC:00:00:00:00:00", "Static random")]
    public void TheRandomAddressKindIsInItsTopBits(string address, string value)
        => Assert.Equal(value, AdvertisementText.AddressType(BleAddressType.Random, address));

    /// <summary>
    /// Verifies that a public address shows "Public" whatever its top two
    /// bits are, and that an address whose type the platform does not report
    /// has no Address type row.
    /// </summary>
    [Theory]
    [InlineData("5C:3A:91:E2:0B:47")]
    [InlineData("DC:3A:91:E2:0B:47")]
    public void TheTopBitsAreDecodedOnlyForARandomAddress(string address)
    {
        // Arrange
        var publicAddress = Android() with
        {
            PlatformId = address,
            Track = Android().Track with { Packet = Android().Track.Packet with { AddressType = BleAddressType.Public } },
        };
        var unreported = publicAddress with
        {
            Track = publicAddress.Track with { Packet = publicAddress.Track.Packet with { AddressType = null } },
        };

        // Act
        var publicPage = AdvertisementView.Build(publicAddress, Now);
        var unreportedPage = AdvertisementView.Build(unreported, Now);

        // Assert
        Assert.Equal("Public", publicPage.Summary.Single(r => r.Label == "Address type").Value);
        Assert.Equal("Public", publicPage.Identity.Single(r => r.Label == "Address type").Value);
        Assert.Null(AdvertisementText.AddressType(null, address));
        Assert.DoesNotContain(unreportedPage.Summary, r => r.Label == "Address type");
        Assert.DoesNotContain(unreportedPage.Identity, r => r.Label == "Address type");
        Assert.Equal(["Address", "Address age"], unreportedPage.Summary.Take(2).Select(r => r.Label));
    }

    /// <summary>Verifies the duration texts.</summary>
    [Theory]
    [InlineData(14, "14 s")]
    [InlineData(134, "2 min 14 s")]
    [InlineData(3780, "1 h 3 min")]
    public void DurationsAreInTheLargestUnits(int seconds, string text)
        => Assert.Equal(text, AdvertisementText.Duration(TimeSpan.FromSeconds(seconds)));

    /// <summary>Verifies the registration mode text with and without an advertised serial number.</summary>
    [Fact]
    public void RegistrationModeFollowsTheName()
    {
        Assert.Equal("On", AdvertisementText.RegistrationMode($"{ProductConstants.DeviceName} 7030"));
        Assert.Equal("Off", AdvertisementText.RegistrationMode(BlueConnectConstants.AnonymousDeviceName));
    }

    /// <summary>Verifies the slot texts for every pair of flags.</summary>
    [Theory]
    [InlineData(0x00, "None")]
    [InlineData(0x01, "Low")]
    [InlineData(0x02, "High")]
    [InlineData(0x03, "High, low")]
    public void SlotsPinnedNamesTheSlots(byte status, string text)
        => Assert.Equal(text, AdvertisementText.SlotsPinned(status));

    /// <summary>Verifies the Recognized by text for every pair of token matches.</summary>
    [Theory]
    [InlineData(false, false, "None")]
    [InlineData(true, false, "Low")]
    [InlineData(false, true, "High")]
    [InlineData(true, true, "High, low")]
    public void RecognizedByNamesTheSlots(bool low, bool high, string text)
        => Assert.Equal(text, AdvertisementText.RecognizedBy(Android().Track with { LowTokenMatches = low, HighTokenMatches = high }));

    private static string Text(CardPart part) => part switch
    {
        ValuePart v => v.Text,
        LinePart l => l.Text,
        _ => part.GetType().Name,
    };

    /// <summary>
    /// The text for model code 1, which status 0x22 carries: "1, " and the
    /// name when <see cref="ProductConstants.Models"/> lists code 1, and "1"
    /// when it does not.
    /// </summary>
    private static string ModelOneText => ProductConstants.Models.TryGetValue(1, out var name) ? $"1, {name}" : "1";

    /// <summary>The two bytes of <see cref="BlueConnectConstants.ManufacturerCompanyId"/> in the order of manufacturer data, low byte first.</summary>
    private static byte[] CompanyIdBytes =>
        [(byte)(BlueConnectConstants.ManufacturerCompanyId & 0xFF), (byte)(BlueConnectConstants.ManufacturerCompanyId >> 8)];

    /// <summary>
    /// The sixteen bytes of <see cref="BlueConnectConstants.LinkServiceUuid"/> in
    /// the order of an AD structure, which is the reverse of the written order.
    /// </summary>
    private static byte[] ServiceUuidBytes
    {
        get
        {
            var bytes = Convert.FromHexString(BlueConnectConstants.LinkServiceUuid.Replace("-", string.Empty, StringComparison.Ordinal));
            Array.Reverse(bytes);
            return bytes;
        }
    }

    /// <summary>Each byte as two upper-case hex digits, with a space between bytes.</summary>
    private static string SpacedHex(byte[] bytes) => string.Join(' ', bytes.Select(b => b.ToString("X2")));

    /// <summary>
    /// The advertisement of the design: kit 7030 in registration mode, recognized
    /// by its high-slot token, as the Android scanner reports it.
    /// </summary>
    private static Ad Android() => new(
        "AEFFF50F7461F6BC",
        "5C:3A:91:E2:0B:47",
        $"{ProductConstants.DeviceName} 7030",
        true,
        new Rssi(-56, -71, -49),
        Now - TimeSpan.FromMilliseconds(100),
        1,
        new AdvertisementTrack(
            1284, Now - TimeSpan.FromSeconds(134), Now - TimeSpan.FromSeconds(134), 4, TimeSpan.FromMilliseconds(105),
            false, true, 0x22, 1,
            new PacketDetails
            {
                AdvertisingData = AdvertisingData,
                ScanResponse = ScanResponse,
                IsLegacy = true,
                PrimaryPhy = 1,
                SecondaryPhy = 0,
                TxPower = PacketDetails.TxPowerNotPresent,
                AddressType = BleAddressType.Random,
                PlatformIdIsAddress = true,
            }));

    private sealed record Ad(
        string Id, string PlatformId, string LocalName, bool IsConnectable, Rssi Rssi, DateTimeOffset Timestamp, int Model,
        AdvertisementTrack Track) : IAdvertisement
    {
        public bool IsSecured => true;
        public ReadOnlyMemory<byte> IdentityTokens => ReadOnlyMemory<byte>.Empty;
        public bool Equals(IAdvertisement? other) => other?.Id == Id;
    }
}
