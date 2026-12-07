// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;
using StonyGrey.Shared.Services.Abstractions;

namespace Zaffre.Services.Abstractions;

/// <summary>
/// One-shot commands against a scanned device, each under one registration
/// role: connect, run, disconnect. The device enforces the role's tier. Calls
/// are serialized, because the board accepts one central.
/// </summary>
public interface ICommandService : IService
{
    /// <summary>
    /// Opens the session of <see cref="ISessionService"/> with the device, in
    /// the tier of <paramref name="role"/>.
    /// </summary>
    Task Connect(IAdvertisement advertisement, RegistrationRole role, CancellationToken cancellationToken = default);

    /// <summary>Closes the session of <see cref="ISessionService"/>.</summary>
    Task Disconnect(CancellationToken cancellationToken = default);

    /// <summary>
    /// Runs <paramref name="action"/> over one session with the device. When
    /// the session of <see cref="ISessionService"/> is open with the device,
    /// the action runs in it, and <paramref name="role"/> must be its tier.
    /// Otherwise this connects, runs the action, and disconnects.
    /// </summary>
    Task<T> Run<T>(IAdvertisement advertisement, RegistrationRole role, Func<ISecurePeripheral, Task<T>> action, CancellationToken cancellationToken = default);

    Task<double> GetTemperature(IAdvertisement advertisement, RegistrationRole role, CancellationToken cancellationToken = default);

    Task<uint> GetAdvertisingInterval(IAdvertisement advertisement, RegistrationRole role, CancellationToken cancellationToken = default);

    Task<uint> SetAdvertisingInterval(IAdvertisement advertisement, RegistrationRole role, uint intervalMs, CancellationToken cancellationToken = default);
}
