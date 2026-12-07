// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.Shared.Services.Abstractions;

namespace Zaffre.Services.Abstractions;

/// <summary>
/// The firmware update card's state: the version the device reported, the chosen image,
/// and the running update. <see cref="Progress"/> runs from 0 to 1 during the
/// upload and is null outside it. <see cref="Failure"/> is the exception that
/// ended the last update, and null when the update is running, succeeded, or
/// was canceled. <see cref="Status"/> of a failed update holds that
/// exception's message, which is the sentence the app shows. A program that
/// words a failure for itself reads <see cref="Failure"/>.
/// </summary>
public sealed record FirmwareUpdateState(
    string? DeviceVersion = null,
    string? ImageName = null,
    string? ImageVersion = null,
    int ImageLength = 0,
    bool IsRunning = false,
    double? Progress = null,
    string Status = "",
    Exception? Failure = null);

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

    /// <summary>Sends the chosen image and completes when the update has ended. The result is in <see cref="FirmwareUpdateState.Status"/>, and a failure is also in <see cref="FirmwareUpdateState.Failure"/>.</summary>
    Task Update(string deviceId, CancellationToken cancellationToken = default);

    /// <summary>Stops a running update.</summary>
    void Cancel();
}
