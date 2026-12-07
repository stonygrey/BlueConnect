// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Security.Cryptography;

namespace StonyGrey.BlueConnect.Secure;

/// <summary>
/// A long-term link identity: an X25519 static key pair. The key is the
/// identity. Trust comes from the registration ceremony, in which both sides pin
/// each other's key after a button press on the device.
/// </summary>
public sealed class LinkIdentity
{
    public byte[] StaticPrivateKey { get; }

    public byte[] StaticPublicKey { get; }

    public LinkIdentity(byte[] staticPrivateKey)
    {
        ArgumentNullException.ThrowIfNull(staticPrivateKey);
        ArgumentOutOfRangeException.ThrowIfNotEqual(staticPrivateKey.Length, LinkProtocol.KeyLength);

        StaticPrivateKey = staticPrivateKey;
        using var keyPair = LinkProtocol.Protocol.CreateKeyPair(staticPrivateKey);
        StaticPublicKey = (byte[])keyPair.PublicKey.Clone();
    }

    public static LinkIdentity Generate()
    {
        var privateKey = new byte[LinkProtocol.KeyLength];
        RandomNumberGenerator.Fill(privateKey);
        return new LinkIdentity(privateKey);
    }
}

/// <summary>
/// Link security for one session. A null <see cref="PinnedPeerKey"/> accepts
/// any peer, which is used only during the registration ceremony. Otherwise the
/// handshake fails unless the peer proves the pinned key. <see
/// cref="Endorsement"/> is an optional endorsement of <see cref="Identity"/>,
/// sent in Noise XX message 3.
/// </summary>
public sealed record LinkSecurity(LinkIdentity Identity, byte[]? PinnedPeerKey, byte[]? Endorsement = null);
