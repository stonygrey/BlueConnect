// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

namespace StonyGrey.BlueConnect.CoreBluetooth;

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
