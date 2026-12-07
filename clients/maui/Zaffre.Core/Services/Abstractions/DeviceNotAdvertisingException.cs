// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

namespace Zaffre.Services.Abstractions;

/// <summary>
/// What <see cref="INoiseCredentialService.FindDevice"/> throws when a registered
/// device does not advertise within the time it scans for. <see
/// cref="Exception.Message"/> is the sentence the app shows, which names the
/// app's Security page. A program with no such page writes its own sentence
/// from <see cref="DeviceName"/>.
/// </summary>
public sealed class DeviceNotAdvertisingException(string deviceName, Exception? innerException)
    : BleTransportException(
        $"{deviceName} is not advertising to this app. It may be out of range, or it may have been reset. To register again, unregister on the Security page first.",
        innerException)
{
    /// <summary>The name the app shows for the device.</summary>
    public string DeviceName { get; } = deviceName;
}
