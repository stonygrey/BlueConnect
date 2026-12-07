// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

namespace StonyGrey.BlueConnect.Link;

/// <summary>
/// The link commands of <c>proto/link.proto</c> over a connected <see
/// cref="IPeripheral"/>, and <see cref="Send"/> for the application's own
/// commands. A command throws <see cref="CommandException"/> when the device
/// rejects it, <see cref="BleTransportException"/> when the link fails, and
/// <see cref="TimeoutException"/> when it takes longer than the command
/// timeout.
///
/// <see cref="IAsyncDisposable.DisposeAsync"/> ends the session. It sends
/// <c>Close</c>, and the device then disconnects. <see
/// cref="IDisposable.Dispose"/> sends nothing and disconnects from this side.
/// </summary>
public interface ISecurePeripheral : IDisposable, IAsyncDisposable
{
    /// <summary>The underlying peripheral. Owned: disposing this instance disposes it.</summary>
    IPeripheral Peripheral { get; }

    /// <summary>
    /// Runs the Noise handshake now. Without this call, the first command
    /// after connecting runs it.
    /// </summary>
    Task Establish(CancellationToken cancellationToken = default);

    /// <summary>
    /// Sends one application request and returns the device's response.
    /// <paramref name="request"/> is an encoded <c>Request</c> of the
    /// application's .proto file, and the return value is an encoded
    /// <c>Response</c> of that file. This class does not decode either one. It
    /// adds the request id in front of the request, and reads the id, status
    /// and detail from the response. Those are fields 1 to 3, which the
    /// application's file reserves along with 100 to 199.
    /// </summary>
    Task<byte[]> Send(ReadOnlyMemory<byte> request, CancellationToken cancellationToken = default);

    /// <summary>
    /// Runs the registration ceremony over a secure session. The device waits for
    /// the matching button (the first button for low, the second for high) and pins the
    /// session's client key into the requested slot. Returns the device's
    /// static key for the caller to pin. Throws <see
    /// cref="CommandException"/> when the button is not pressed.
    /// </summary>
    Task<byte[]> Register(Protocol.Privilege privilege, CancellationToken cancellationToken = default);

    /// <summary>Clears the caller's own registration slot on the device.</summary>
    Task Unregister(CancellationToken cancellationToken = default);

    /// <summary>
    /// Enrollment (the session must have been opened with the device's
    /// factory enrollment key, which may send nothing else): pins
    /// <paramref name="clientPublicKey"/> into the device's low-privilege
    /// slot, replacing any earlier occupant.
    /// </summary>
    Task Enroll(ReadOnlyMemory<byte> clientPublicKey, CancellationToken cancellationToken = default);

    /// <summary>
    /// Sends one MCUmgr frame (an SMP header and its CBOR body) and returns
    /// the frame MCUmgr on the device replies with. Needs a high privilege
    /// session.
    /// </summary>
    Task<byte[]> McuMgr(ReadOnlyMemory<byte> frame, CancellationToken cancellationToken = default);
}
