// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.Shared.Services.Abstractions;

namespace Zaffre.Services.Abstractions;

/// <summary>
/// The firmware update card's state: the version the device reported, the chosen image,
/// and the running update. <see cref="Progress"/> runs from 0 to 1 during the
/// upload and is null outside it.
/// </summary>
public sealed record FirmwareUpdateState(
    string? DeviceVersion = null,
    string? ImageName = null,
    string? ImageVersion = null,
    int ImageLength = 0,
    bool IsRunning = false,
    double? Progress = null,
    string Status = "");

/// <summary>
/// Updates a device's firmware over a high privilege Noise session. The
/// device refuses the update commands on any other session.
/// </summary>
public interface IFirmwareUpdateService : IObservableService<FirmwareUpdateState>
{
    /// <summary>Reads the MCUboot header of a chosen file. A file that is not a signed image is refused.</summary>
    void ChooseImage(string name, byte[] data);

    /// <summary>Reads the version of the image the device is running.</summary>
    Task ReadVersion(string deviceId, CancellationToken cancellationToken = default);

    /// <summary>Sends the chosen image and completes when the update has ended. The result is in <see cref="FirmwareUpdateState.Status"/>.</summary>
    Task Update(string deviceId, CancellationToken cancellationToken = default);

    /// <summary>Stops a running update.</summary>
    void Cancel();
}
