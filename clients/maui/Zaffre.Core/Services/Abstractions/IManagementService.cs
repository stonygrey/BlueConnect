// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Zaffre.Management;

namespace Zaffre.Services.Abstractions;

/// <summary>
/// Runs one MCUmgr command against a device. Each MCUmgr frame goes through a
/// high privilege Noise session, which the device requires for MCUmgr.
/// </summary>
public interface IManagementService
{
    /// <summary>Opens a session to the device, runs the command, and closes the session.</summary>
    Task<Report> Run(string deviceId, DeviceCommand command, Arguments arguments, CancellationToken cancellationToken = default);

    /// <summary>
    /// Reads the numbers of the MCUmgr groups the device serves. Returns null
    /// when the device does not serve the enumeration group, which is the
    /// group that answers this.
    /// </summary>
    Task<IReadOnlyList<int>?> ReadGroups(string deviceId, CancellationToken cancellationToken = default);
}
