// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

namespace StonyGrey.BlueConnect.WinRT;

/// <summary>
/// Windows advertisement. <see cref="Address"/> carries the raw 48-bit
/// Bluetooth address needed by <see cref="Peripheral"/> to connect, and
/// <see cref="PlatformId"/> is the same address formatted as a MAC string.
/// </summary>
internal sealed record Advertisement(
    string Id,
    string PlatformId,
    string LocalName,
    bool IsConnectable,
    bool IsSecured,
    ReadOnlyMemory<byte> IdentityTokens,
    Rssi Rssi,
    DateTimeOffset Timestamp,
    ulong Address,
    Windows.Devices.Bluetooth.BluetoothAddressType AddressType,
    bool SawService = false,
    bool SawManufacturerData = false) : IAdvertisement
{
    public int Model { get; init; }

    public AdvertisementTrack Track { get; init; } = AdvertisementTrack.Empty;

    public bool Equals(IAdvertisement? other) => other is not null && Id == other.Id;
}
