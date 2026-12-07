// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

namespace StonyGrey.BlueConnect.Droid;

/// <summary>
/// Android advertisement, a plain managed record. Everything is copied out of
/// the Java <c>ScanResult</c> at discovery, so clients hold no Java objects.
/// <see cref="PlatformId"/> is the device address, which
/// <c>BluetoothAdapter.GetRemoteDevice</c> needs to connect.
/// </summary>
internal sealed record Advertisement(
    string Id,
    string PlatformId,
    string LocalName,
    bool IsConnectable,
    bool IsSecured,
    ReadOnlyMemory<byte> IdentityTokens,
    Rssi Rssi,
    DateTimeOffset Timestamp) : IAdvertisement
{
    public int Model { get; init; }

    public AdvertisementTrack Track { get; init; } = AdvertisementTrack.Empty;

    public bool Equals(IAdvertisement? other) => other is not null && Id == other.Id;
}
