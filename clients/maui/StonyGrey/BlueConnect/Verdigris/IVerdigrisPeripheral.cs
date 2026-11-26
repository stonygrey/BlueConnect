// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

namespace StonyGrey.BlueConnect.Verdigris;

/// <summary>
/// The Verdigris commands over a connected <see cref="IPeripheral"/>. A command
/// throws <see cref="VerdigrisException"/> when the device rejects it, <see
/// cref="BleTransportException"/> when the link fails, and <see
/// cref="TimeoutException"/> when it takes longer than the command timeout.
/// </summary>
public interface IVerdigrisPeripheral : IDisposable, IAsyncDisposable
{
    /// <summary>The underlying peripheral. Owned: disposing this instance disposes it.</summary>
    IPeripheral Peripheral { get; }

    Task<byte[]> Echo(ReadOnlyMemory<byte> payload, CancellationToken cancellationToken = default);

    Task<double> SquareRoot(double value, CancellationToken cancellationToken = default);

    Task<ulong> Fibonacci(uint n, CancellationToken cancellationToken = default);

    Task<DateTimeOffset> GetTime(CancellationToken cancellationToken = default);

    Task SetTime(DateTimeOffset time, CancellationToken cancellationToken = default);

    /// <summary>Reads the app-controlled LED (LED 1 on the DK). Low privilege.</summary>
    Task<bool> GetLed(CancellationToken cancellationToken = default);

    /// <summary>Switches the app-controlled LED; returns the resulting state. High privilege.</summary>
    Task<bool> SetLed(bool on, CancellationToken cancellationToken = default);

    /// <summary>
    /// Sets the serial number (persisted on-device), which the device
    /// advertises as its name while in pairing mode; returns it as
    /// advertised. High privilege.
    /// </summary>
    Task<string> SetSerialNumber(ushort serialNumber, CancellationToken cancellationToken = default);

    /// <summary>Reads the serial number, as the device advertises it in pairing mode. Low privilege.</summary>
    Task<string> GetSerialNumber(CancellationToken cancellationToken = default);

    /// <summary>
    /// Runs the pairing ceremony over a secure session. The device waits for
    /// the matching button (Button 2 for low, Button 3 for high) and pins the
    /// session's client key into the requested slot. Returns the device's
    /// static key for the caller to pin. Throws <see
    /// cref="VerdigrisException"/> when the button is not pressed.
    /// </summary>
    Task<byte[]> Pair(Protocol.Privilege privilege, CancellationToken cancellationToken = default);

    /// <summary>Clears the caller's own pairing slot on the device.</summary>
    Task Unpair(CancellationToken cancellationToken = default);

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
