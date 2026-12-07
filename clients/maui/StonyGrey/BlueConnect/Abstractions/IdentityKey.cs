// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Security.Cryptography;

namespace StonyGrey.BlueConnect.Abstractions;

/// <summary>
/// What a scanner needs to recognize one registered device: the token key for one
/// privilege slot, and the id to list the device under. A client registered in both
/// slots gives the scanner two keys with the same id.
/// </summary>
/// <param name="DeviceId">The id the scanner gives the device at every address.</param>
/// <param name="Slot">The slot of the advertised tokens the key belongs to: 0 for low, 1 for high.</param>
/// <param name="Key">The token key. It verifies tokens and cannot open a session.</param>
public sealed record IdentityKey(string DeviceId, int Slot, byte[] Key)
{
    /// <summary>
    /// The token a device holding <paramref name="key"/> advertises for
    /// <paramref name="nonce"/>: the nonce, then the first bytes of
    /// HMAC-SHA256 of the nonce.
    /// </summary>
    public static byte[] CreateToken(ReadOnlySpan<byte> key, ReadOnlySpan<byte> nonce)
    {
        ArgumentOutOfRangeException.ThrowIfNotEqual(nonce.Length, BlueConnectConstants.IdentityTokenNonceLength);

        var token = new byte[BlueConnectConstants.IdentityTokenLength];
        nonce.CopyTo(token);
        Span<byte> mac = stackalloc byte[HMACSHA256.HashSizeInBytes];
        HMACSHA256.HashData(key, nonce, mac);
        mac[..BlueConnectConstants.IdentityTokenTagLength].CopyTo(token.AsSpan(BlueConnectConstants.IdentityTokenNonceLength));
        return token;
    }

    /// <summary>
    /// True when the advertised tokens carry a valid token for this key in
    /// its slot. A match is a hint, because a recorded advertisement can be
    /// replayed. The link handshake authenticates the device.
    /// </summary>
    public bool Matches(ReadOnlySpan<byte> identityTokens)
    {
        var offset = Slot * BlueConnectConstants.IdentityTokenLength;
        if (Slot < 0 || identityTokens.Length < offset + BlueConnectConstants.IdentityTokenLength)
        {
            return false;
        }

        var token = identityTokens.Slice(offset, BlueConnectConstants.IdentityTokenLength);
        var expected = CreateToken(Key, token[..BlueConnectConstants.IdentityTokenNonceLength]);
        return CryptographicOperations.FixedTimeEquals(expected, token);
    }
}
