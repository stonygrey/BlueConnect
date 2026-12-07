// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Security.Cryptography;
using System.Text;

using Org.BouncyCastle.Math.EC.Rfc7748;

using StonyGrey.BlueConnect.Abstractions;

namespace StonyGrey.BlueConnect.Secure;

/// <summary>
/// Recognizes a registered device from its advertisement. The device's address
/// changes and no bond exists to resolve it. The manufacturer data carries one
/// token per privilege slot: a nonce and a truncated HMAC of it, redrawn with
/// every address.
///
/// The HMAC key is HKDF-SHA256 (no salt, info <c>BlueConnectAdv/1</c>) of the
/// X25519 shared secret between this client's static key and the device's. Both
/// sides can compute it once they have pinned each other.
///
/// A match is a hint. A recorded token can be replayed, so the handshake's pin
/// check still authenticates the device. The firmware's counterpart is
/// <c>link_adv_tokens</c>.
/// </summary>
public static class AdvertisingIdentity
{
    private static readonly byte[] Info = Encoding.ASCII.GetBytes("BlueConnectAdv/1");

    /// <summary>
    /// Derives the token key for one registration. Returns null when the peer key
    /// is a low-order point, which the device refuses in the same way.
    /// </summary>
    public static byte[]? DeriveKey(LinkIdentity identity, ReadOnlySpan<byte> peerPublicKey)
    {
        ArgumentNullException.ThrowIfNull(identity);
        ArgumentOutOfRangeException.ThrowIfNotEqual(peerPublicKey.Length, LinkProtocol.KeyLength);

        var shared = new byte[LinkProtocol.KeyLength];
        try
        {
            if (!X25519.CalculateAgreement(identity.StaticPrivateKey, 0, peerPublicKey.ToArray(), 0, shared, 0))
            {
                return null;
            }

            return HKDF.DeriveKey(HashAlgorithmName.SHA256, shared, LinkProtocol.KeyLength, salt: null, info: Info);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(shared);
        }
    }

    /// <summary>
    /// The id a scanner gives a recognized device: the first eight bytes of the
    /// SHA-256 of the device's public key, in hex. It is the same for every
    /// client and both tiers.
    /// </summary>
    public static string DeviceId(ReadOnlySpan<byte> devicePublicKey)
    {
        ArgumentOutOfRangeException.ThrowIfNotEqual(devicePublicKey.Length, LinkProtocol.KeyLength);

        Span<byte> digest = stackalloc byte[SHA256.HashSizeInBytes];
        SHA256.HashData(devicePublicKey, digest);
        return Convert.ToHexString(digest[..8]);
    }

    /// <summary>
    /// What the scanner needs to recognize the device in one tier
    /// (<see cref="IScanner.IdentityKeys"/>).
    /// </summary>
    /// <param name="key">The registration's token key, from <see cref="DeriveKey"/>.</param>
    public static IdentityKey ScannerKey(ReadOnlySpan<byte> devicePublicKey, Tier tier, byte[] key)
        => new(DeviceId(devicePublicKey), tier == Tier.High ? 1 : 0, key);

    /// <summary>The token a device holding <paramref name="key"/> advertises for <paramref name="nonce"/>.</summary>
    public static byte[] CreateToken(ReadOnlySpan<byte> key, ReadOnlySpan<byte> nonce)
        => IdentityKey.CreateToken(key, nonce);

    /// <summary>
    /// True when the advertised tokens carry a valid token for
    /// <paramref name="key"/> in the slot of <paramref name="tier"/>.
    /// </summary>
    public static bool Matches(ReadOnlySpan<byte> key, ReadOnlySpan<byte> identityTokens, Tier tier)
        => new IdentityKey(string.Empty, tier == Tier.High ? 1 : 0, key.ToArray()).Matches(identityTokens);
}
