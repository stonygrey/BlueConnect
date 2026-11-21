// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Secure;

/// <summary>
/// The Noise suite and its sizes. XX is for first contact, when both static
/// keys are exchanged. IK is for a side that already holds the peer's key, and
/// takes one round trip less. The firmware implements both in C and selects by
/// the length of the first handshake frame.
/// </summary>
public static class LinkProtocol
{
    public const string Name = "Noise_XX_25519_AESGCM_SHA256";

    public const string PinnedName = "Noise_IK_25519_AESGCM_SHA256";

    /// <summary>X25519 key length.</summary>
    public const int KeyLength = 32;

    /// <summary>AES-GCM authentication tag length.</summary>
    public const int TagLength = 16;

    public static readonly Torann.NoiseProtocol Protocol = Torann.NoiseProtocol.Parse(Name);

    public static readonly Torann.NoiseProtocol PinnedProtocol = Torann.NoiseProtocol.Parse(PinnedName);
}
