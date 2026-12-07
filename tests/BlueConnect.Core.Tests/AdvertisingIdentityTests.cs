// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

namespace StonyGrey.BlueConnect.Core.Tests;

public class AdvertisingIdentityTests
{
    private static readonly byte[] Nonce = [0x10, 0x20, 0x30, 0x40];

    /// <summary>Verifies that the client and the device derive the same key from opposite halves of the registration.</summary>
    [Fact]
    public void DeriveKey_FromEitherSide_IsTheSameKey()
    {
        // Arrange
        var client = LinkIdentity.Generate();
        var device = LinkIdentity.Generate();

        // Act
        var clientKey = AdvertisingIdentity.DeriveKey(client, device.StaticPublicKey);
        var deviceKey = AdvertisingIdentity.DeriveKey(device, client.StaticPublicKey);

        // Assert
        Assert.NotNull(clientKey);
        Assert.Equal(clientKey, deviceKey);
    }

    /// <summary>
    /// Verifies the derivation against a fixed vector, so that a change to the
    /// HKDF inputs or the token layout cannot go unnoticed: the firmware
    /// computes the same bytes in C.
    /// </summary>
    [Fact]
    public void DeriveKey_AndToken_MatchTheFixedVector()
    {
        // Arrange: the RFC 7748 section 6.1 key pairs.
        var alice = new LinkIdentity(Convert.FromHexString("77076D0A7318A57D3C16C17251B26645DF4C2F87EBC0992AB177FBA51DB92C2A"));
        var bobPublic = Convert.FromHexString("DE9EDB7D7B7DC1B4D35B61C2ECE435373F8343C85B78674DADFC7E146F882B4F");

        // Act
        var key = AdvertisingIdentity.DeriveKey(alice, bobPublic)!;
        var token = AdvertisingIdentity.CreateToken(key, Nonce);

        // Assert
        Assert.Equal("3DE8821907D628A2449FF0D9A476D55F2C2D68EB92610E60A1260AB72953589C", Convert.ToHexString(key));
        Assert.Equal("1020304023EB49BE", Convert.ToHexString(token));
    }

    /// <summary>Verifies that a token is recognized in its own slot only.</summary>
    [Fact]
    public void Matches_TokenInTheLowSlot_MatchesLowAndNotHigh()
    {
        // Arrange
        var key = AdvertisingIdentity.DeriveKey(LinkIdentity.Generate(), LinkIdentity.Generate().StaticPublicKey)!;
        var tokens = new byte[2 * BlueConnectConstants.IdentityTokenLength];
        Random.Shared.NextBytes(tokens);
        AdvertisingIdentity.CreateToken(key, Nonce).CopyTo(tokens, 0);

        // Act
        var low = AdvertisingIdentity.Matches(key, tokens, Tier.Low);
        var high = AdvertisingIdentity.Matches(key, tokens, Tier.High);

        // Assert
        Assert.True(low);
        Assert.False(high);
    }

    /// <summary>Verifies that another registration's key does not recognize the token.</summary>
    [Fact]
    public void Matches_TokenFromAnotherRegistration_DoesNotMatch()
    {
        // Arrange
        var device = LinkIdentity.Generate();
        var key = AdvertisingIdentity.DeriveKey(LinkIdentity.Generate(), device.StaticPublicKey)!;
        var otherKey = AdvertisingIdentity.DeriveKey(LinkIdentity.Generate(), device.StaticPublicKey)!;
        var tokens = new byte[2 * BlueConnectConstants.IdentityTokenLength];
        AdvertisingIdentity.CreateToken(key, Nonce).CopyTo(tokens, BlueConnectConstants.IdentityTokenLength);

        // Act
        var matches = AdvertisingIdentity.Matches(otherKey, tokens, Tier.High);

        // Assert
        Assert.False(matches);
    }

    /// <summary>Verifies that an advertisement without tokens matches nothing.</summary>
    [Fact]
    public void Matches_NoTokens_DoesNotMatch()
    {
        // Arrange
        var key = AdvertisingIdentity.DeriveKey(LinkIdentity.Generate(), LinkIdentity.Generate().StaticPublicKey)!;

        // Act
        var matches = AdvertisingIdentity.Matches(key, ReadOnlySpan<byte>.Empty, Tier.Low);

        // Assert
        Assert.False(matches);
    }

    /// <summary>Verifies that the manufacturer data parses into the status flag and both tokens.</summary>
    [Fact]
    public void Parse_VersionOnePayload_YieldsStatusAndTokens()
    {
        // Arrange
        var payload = new byte[2 + 2 * BlueConnectConstants.IdentityTokenLength];
        payload[0] = BlueConnectConstants.HighPrivilegeRegisteredFlag;
        payload[1] = BlueConnectConstants.AdvertisementFormatVersion;
        for (var i = 2; i < payload.Length; i++)
        {
            payload[i] = (byte)i;
        }

        // Act
        var state = AdvertisedState.Parse(payload);

        // Assert
        Assert.NotNull(state);
        Assert.True(state.Value.IsSecured);
        Assert.Equal(payload[2..], state.Value.IdentityTokens.ToArray());
    }

    /// <summary>Verifies that the status byte of an older firmware still parses, with no tokens.</summary>
    [Fact]
    public void Parse_StatusByteOnly_YieldsStatusAndNoTokens()
    {
        // Arrange
        byte[] payload = [0x00];

        // Act
        var state = AdvertisedState.Parse(payload);

        // Assert
        Assert.NotNull(state);
        Assert.False(state.Value.IsSecured);
        Assert.True(state.Value.IdentityTokens.IsEmpty);
    }

    /// <summary>
    /// Verifies that the model code is read from bits 7 to 5 of the status byte
    /// and the registration state from bits 0 and 1, each without regard to the other.
    /// </summary>
    [Theory]
    [InlineData(0x00, 0, false)]
    [InlineData(0x01, 0, true)]
    [InlineData(0x02, 0, true)]
    [InlineData(0x03, 0, true)]
    [InlineData(0x20, 1, false)]
    [InlineData(0x41, 2, true)]
    [InlineData(0x62, 3, true)]
    [InlineData(0xE3, 7, true)]
    public void Parse_ModelBits_YieldModelAndRegistrationState(byte status, int model, bool secured)
    {
        // Arrange
        byte[] payload = [status, BlueConnectConstants.AdvertisementFormatVersion];

        // Act
        var state = AdvertisedState.Parse(payload);

        // Assert
        Assert.NotNull(state);
        Assert.Equal(model, state.Value.Model);
        Assert.Equal(secured, state.Value.IsSecured);
    }

    /// <summary>Verifies that the reserved bits 4 to 2 change neither the model code nor the registration state.</summary>
    [Theory]
    [InlineData(0x1C, 0, false)]
    [InlineData(0x5D, 2, true)]
    [InlineData(0x7C, 3, false)]
    public void Parse_ReservedBitsSet_AreIgnored(byte status, int model, bool secured)
    {
        // Arrange
        byte[] payload = [status, BlueConnectConstants.AdvertisementFormatVersion];

        // Act
        var state = AdvertisedState.Parse(payload);

        // Assert
        Assert.NotNull(state);
        Assert.Equal(model, state.Value.Model);
        Assert.Equal(secured, state.Value.IsSecured);
    }
}
