// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;
using StonyGrey.BlueConnect.Link;
using StonyGrey.Shared.Services.Abstractions;

namespace Zaffre.Services.Abstractions;

/// <summary>
/// The open session: the device it is with and its tier. Both are null when no
/// session is open. <paramref name="Lost"/> is true when the last session ended
/// because its connection closed (e.g. the device reset), and false when
/// <see cref="ISessionService.Close"/> ended it. A script reads it to tell the
/// two apart, because after a loss its commands must not connect for themselves.
/// </summary>
public sealed record SessionState(string? DeviceId = null, RegistrationRole? Role = null, bool Lost = false)
{
    public bool IsOpen => DeviceId is not null;
}

/// <summary>
/// The one session a user or a script has opened and has not yet closed. While
/// it is open, the services that send commands to its device send them through
/// it. With no session open, each of them connects for its own work and
/// disconnects afterwards. The device accepts one central, so there is at most
/// one open session.
/// </summary>
public interface ISessionService : IObservableService<SessionState>
{
    /// <summary>
    /// Connects to the device and runs the Noise handshake. Throws <see
    /// cref="InvalidOperationException"/> when a session is already open.
    /// </summary>
    Task Open(IAdvertisement advertisement, RegistrationRole role, LinkSecurity security, CancellationToken cancellationToken = default);

    /// <summary>
    /// Disconnects. With no session open, it clears <see
    /// cref="SessionState.Lost"/> and does nothing else.
    /// </summary>
    Task Close(CancellationToken cancellationToken = default);

    /// <summary>The open session when it is with this device, and null otherwise.</summary>
    ISecurePeripheral? With(string deviceId);
}
