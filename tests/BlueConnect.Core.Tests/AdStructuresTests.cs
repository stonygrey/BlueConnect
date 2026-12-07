// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

namespace StonyGrey.BlueConnect.Core.Tests;

public class AdStructuresTests
{
    /// <summary>
    /// The advertising data of kit 2233 with both slots pinned: flags, then the
    /// manufacturer data, which starts with <see cref="CompanyIdBytes"/>.
    /// </summary>
    internal static readonly byte[] AdvertisingData =
        [0x02, 0x01, 0x06, 0x15, 0xFF, .. CompanyIdBytes, .. Convert.FromHexString("63018DB2644A7B1A525900F419D53963C5FE")];

    /// <summary>The scan response out of registration mode: the link service UUID.</summary>
    internal static readonly byte[] ScanResponse = [0x11, 0x07, .. ServiceUuidBytes];

    /// <summary>The scan response in registration mode: the link service UUID, then the serial number "7030".</summary>
    internal static readonly byte[] RegistrationScanResponse = [0x11, 0x07, .. ServiceUuidBytes, .. Convert.FromHexString("050937303330")];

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

    /// <summary>
    /// Verifies that the BlueConnect advertising data parses into the flags and
    /// the manufacturer data, with the offsets of their length bytes.
    /// </summary>
    [Fact]
    public void TheAdvertisingDataHasTheFlagsAndTheManufacturerData()
    {
        // Act
        var parsed = AdStructures.Parse(AdvertisingData);

        // Assert
        Assert.Equal([(0, AdStructures.Flags, 1), (3, AdStructures.ManufacturerData, 20)],
            parsed.Structures.Select(s => (s.Offset, s.Type, s.Data.Length)));
        Assert.Equal(25, parsed.SignificantLength);
        Assert.Null(parsed.TruncatedAt);
        Assert.Equal([0x06], parsed.Structures[0].Data.ToArray());
    }

    /// <summary>Verifies the two scan responses: the UUID alone, and the UUID and the local name.</summary>
    [Fact]
    public void TheScanResponsesHaveTheUuidAndTheName()
    {
        // Act
        var plain = AdStructures.Parse(ScanResponse);
        var registration = AdStructures.Parse(RegistrationScanResponse);

        // Assert
        Assert.Equal([(0, AdStructures.CompleteServiceUuids128)], plain.Structures.Select(s => (s.Offset, s.Type)));
        Assert.Equal(18, plain.SignificantLength);
        Assert.Equal([(0, AdStructures.CompleteServiceUuids128), (18, AdStructures.CompleteLocalName)],
            registration.Structures.Select(s => (s.Offset, s.Type)));
        Assert.Equal(24, registration.SignificantLength);
        Assert.Equal("7030", System.Text.Encoding.ASCII.GetString(registration.Structures[1].Data.Span));
    }

    /// <summary>Verifies that a zero length byte ends the walk, and that the zero padding after it is not significant.</summary>
    [Fact]
    public void ZeroPaddingEndsTheWalk()
    {
        // Arrange
        byte[] bytes = [.. AdvertisingData, .. new byte[37]];

        // Act
        var parsed = AdStructures.Parse(bytes);

        // Assert
        Assert.Equal(2, parsed.Structures.Count);
        Assert.Equal(25, parsed.SignificantLength);
        Assert.Null(parsed.TruncatedAt);
    }

    /// <summary>Verifies that a structure whose length runs past the end is not returned, and that its offset is recorded.</summary>
    [Fact]
    public void ATruncatedStructureIsNotReturned()
    {
        // Arrange
        byte[] bytes = [0x02, 0x01, 0x06, 0x05, 0x09, 0x37];

        // Act
        var parsed = AdStructures.Parse(bytes);

        // Assert
        Assert.Single(parsed.Structures);
        Assert.Equal(3, parsed.TruncatedAt);
        Assert.Equal(3, parsed.SignificantLength);
    }

    /// <summary>Verifies that empty input has no structures and no significant bytes.</summary>
    [Fact]
    public void EmptyInputHasNoStructures()
    {
        // Act
        var parsed = AdStructures.Parse(ReadOnlyMemory<byte>.Empty);

        // Assert
        Assert.Empty(parsed.Structures);
        Assert.Equal(0, parsed.SignificantLength);
        Assert.Null(parsed.TruncatedAt);
    }

    /// <summary>
    /// Verifies that the 62-byte record Android reports is split at 25 both
    /// out of registration mode (43 significant bytes) and in it (49).
    /// </summary>
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void AJoinedRecordIsSplitAfterTheAdvertisingData(bool registration)
    {
        // Arrange
        var scanResponse = registration ? RegistrationScanResponse : ScanResponse;
        byte[] joined = [.. AdvertisingData, .. scanResponse];
        byte[] record = [.. joined, .. new byte[62 - joined.Length]];

        // Act
        var split = AdStructures.SplitJoinedRecord(record);

        // Assert
        Assert.NotNull(split);
        Assert.Equal(AdvertisingData, split.AdvertisingData.ToArray());
        Assert.Equal(scanResponse, split.ScanResponse.ToArray());
    }

    /// <summary>
    /// Verifies that the advertising data alone gives no split, because it
    /// could be split at 0, 3, or 25.
    /// </summary>
    [Fact]
    public void TheAdvertisingDataAloneIsAmbiguous()
    {
        // Act
        var split = AdStructures.SplitJoinedRecord(AdvertisingData);

        // Assert
        Assert.Null(split);
    }

    /// <summary>Verifies that a record with a truncated structure gives no split.</summary>
    [Fact]
    public void ATruncatedRecordIsNotSplit()
    {
        // Arrange
        byte[] record = [.. AdvertisingData, .. ScanResponse[..10]];

        // Act
        var split = AdStructures.SplitJoinedRecord(record);

        // Assert
        Assert.Null(split);
    }

    /// <summary>Verifies that the scan response's UUID reads as the link service UUID.</summary>
    [Fact]
    public void AUuidIsShownInReverseByteOrder()
    {
        // Act
        var uuid = AdStructures.FormatUuid128(ScanResponse.AsSpan(2, 16));

        // Assert
        Assert.Equal(BlueConnectConstants.LinkServiceUuid, uuid);
    }

    /// <summary>Verifies that the company id is read little-endian.</summary>
    [Fact]
    public void TheCompanyIdIsLittleEndian()
    {
        // Act and assert
        Assert.Equal((ushort)0x0059, AdStructures.CompanyId([0x59, 0x00, 0x01]));
        Assert.Null(AdStructures.CompanyId([0x59]));
    }

    /// <summary>Verifies the fields of the status byte for the values the kits send and for the reserved bits.</summary>
    [Theory]
    [InlineData(0x22, 1, 0, false, true)]
    [InlineData(0x63, 3, 0, true, true)]
    [InlineData(0x1C, 0, 7, false, false)]
    [InlineData(0x00, 0, 0, false, false)]
    public void TheStatusByteIsDecoded(byte status, int model, int reserved, bool low, bool high)
    {
        // Act
        var state = AdvertisedState.Parse([status, 0x01, .. new byte[16]])!.Value;

        // Assert
        Assert.Equal(status, state.Status);
        Assert.Equal((byte)1, state.FormatVersion);
        Assert.Equal(model, state.Model);
        Assert.Equal(reserved, state.Reserved);
        Assert.Equal(low, state.LowPinned);
        Assert.Equal(high, state.HighPinned);
        Assert.Equal(low || high, state.IsSecured);
        Assert.Equal(16, state.IdentityTokens.Length);
    }

    /// <summary>Verifies that a payload that ends at the status byte has no format version and no tokens.</summary>
    [Fact]
    public void AStatusByteAloneHasNoVersion()
    {
        // Act
        var state = AdvertisedState.Parse([0x22])!.Value;

        // Assert
        Assert.Null(state.FormatVersion);
        Assert.True(state.IdentityTokens.IsEmpty);
    }
}
