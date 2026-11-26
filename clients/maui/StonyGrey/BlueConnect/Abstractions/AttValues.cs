// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

/// <summary>
/// Splits the bytes of one <see cref="IPeripheral.Write"/> call into the ATT
/// values they are sent as: each <paramref name="mtu"/> bytes long, and the
/// last one shorter when the bytes do not divide evenly.
/// </summary>
public static class AttValues
{
    public static IEnumerable<byte[]> Split(byte[] bytes, int mtu)
    {
        var size = Math.Max(1, mtu);
        for (var offset = 0; offset < bytes.Length; offset += size)
        {
            yield return bytes.AsSpan(offset, Math.Min(size, bytes.Length - offset)).ToArray();
        }
    }
}
