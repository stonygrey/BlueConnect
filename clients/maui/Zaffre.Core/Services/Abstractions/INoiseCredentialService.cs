// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;
using StonyGrey.Shared.Services.Abstractions;

namespace Zaffre.Services.Abstractions;

/// <summary>A role's registration state with one device; <see cref="Origin"/> is meaningful only when registered.</summary>
public sealed record NoiseCredentialState(bool IsRegistered, CredentialOrigin Origin = CredentialOrigin.Registered)
{
    public static readonly NoiseCredentialState Unregistered = new(false);
}

/// <summary>
/// A device this app is registered with in at least one role.
/// <see cref="Id"/> is the id the scanner lists the device under.
/// </summary>
public sealed record RegisteredDevice(string Id, string? Name, NoiseCredentialState Low, NoiseCredentialState High)
{
    public NoiseCredentialState For(RegistrationRole role) => role == RegistrationRole.High ? High : Low;
}

/// <summary>Every device this app is registered with, published as one snapshot.</summary>
public sealed record NoiseCredentials(IReadOnlyList<RegisteredDevice> Devices)
{
    /// <summary>The registered device with this id; null when the app is not registered with it.</summary>
    public RegisteredDevice? Find(string? deviceId) => Devices.FirstOrDefault(d => d.Id == deviceId);

    public NoiseCredentialState For(string? deviceId, RegistrationRole role)
        => Find(deviceId)?.For(role) ?? NoiseCredentialState.Unregistered;
}

/// <summary>
/// Holds the app's link identities, one X25519 key pair per privilege role, and
/// its registrations. The app can be registered with any number of devices, in either
/// role or both. A device holds one client per role.
///
/// A registered device is named by the id the scanner gives it (<see
/// cref="IAdvertisement.Id"/>), which stays the same while the device's address
/// changes.
/// </summary>
public interface INoiseCredentialService : IObservableService<NoiseCredentials>
{
    /// <summary>
    /// Security for a session with the device under the given role: always
    /// encrypted, and pinned when the app is registered with that device in
    /// that role.
    /// </summary>
    Task<StonyGrey.BlueConnect.Secure.LinkSecurity> GetLinkSecurity(string deviceId, RegistrationRole role, CancellationToken cancellationToken = default);

    /// <summary>
    /// Runs the registration ceremony for a role, which completes when the device's
    /// button is pressed. Both sides then hold each other's key, and this
    /// identity replaces any client that held the role. Returns the id the
    /// scanner lists the device under.
    /// </summary>
    /// <param name="waitingForButton">
    /// Called once the app is connected and about to send the request, which is
    /// when the device starts waiting for its button.
    /// </param>
    Task<string> Register(IAdvertisement advertisement, RegistrationRole role, Action? waitingForButton = null, CancellationToken cancellationToken = default);

    /// <summary>
    /// Clears the role's registration with the device, on the device and in the
    /// app. If the device is not nearby, or refuses, the app's side is
    /// cleared all the same. Unregister is complete when the app's side is
    /// cleared, because the app then holds no key for the role.
    /// </summary>
    /// <returns>True when the device cleared its slot; false when only the app's side was cleared.</returns>
    Task<bool> Unregister(string deviceId, RegistrationRole role, CancellationToken cancellationToken = default);

    /// <summary>
    /// Records the name to show for a registered device, after the device has
    /// reported its serial number. A registered device advertises no name, so
    /// the stored one is all the app has to show. A name with no serial
    /// number, which is an empty name or the bare device name, is not stored, and the
    /// device keeps the name it has.
    /// </summary>
    Task RememberDeviceName(string deviceId, string name);

    /// <summary>
    /// Finds a device by its id, starting the scan if needed. It waits a
    /// few seconds for a device that has not advertised lately, and throws
    /// <see cref="BleTransportException"/> when it is not seen in time.
    /// </summary>
    Task<IAdvertisement> FindDevice(string deviceId, CancellationToken cancellationToken = default);

    /// <summary>
    /// Installs a USB-provisioned credential. The payload's private key becomes
    /// this app's identity for the role with that one device, and its device
    /// key becomes the pin. Returns the device's id.
    /// </summary>
    Task<string> StorePayload(RegistrationRole role, NoiseQrPayload payload);

    /// <summary>
    /// Enrolls this app's low-tier identity with a device from an enrollment
    /// QR. Opens a session with the payload's enrollment key, sends
    /// <c>Enroll</c> with the low identity's public key, and pins the payload's
    /// device key (<see cref="CredentialOrigin.Enrolled"/>). The enrollment key
    /// is not stored. Returns the device's id.
    /// </summary>
    Task<string> Enroll(IAdvertisement advertisement, NoiseEnrollmentPayload payload, CancellationToken cancellationToken = default);

    /// <summary>
    /// Installs a compact endorsement of this role's existing
    /// Noise static. Stored next to the identity in the same secure store.
    /// Does not rotate the key and does not grant privilege.
    /// </summary>
    Task InstallEndorsement(RegistrationRole role, byte[] blob);

    /// <summary>This role's Noise static public key (created on first use).</summary>
    Task<byte[]> GetStaticPublicKey(RegistrationRole role, CancellationToken cancellationToken = default);
}
