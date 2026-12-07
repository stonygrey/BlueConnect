// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;
using StonyGrey.Shared.Services.Abstractions;

using Zaffre.Trace;

namespace Zaffre.Services.Abstractions;

/// <summary>
/// The switch and the size of <see cref="ILinkCapture"/>, and how much it
/// holds. <paramref name="Capacity"/> and <paramref name="Used"/> are byte
/// counts of the text that <see cref="ILinkCapture.Export"/> returns, and
/// <paramref name="Lines"/> is the number of lines in it.
/// </summary>
public sealed record LinkCaptureState(bool IsEnabled, int Capacity, int Used, int Lines)
{
    public const int Megabyte = 1 << 20;

    public const int DefaultCapacity = 8 * Megabyte;

    /// <summary>The capacities that <see cref="ILinkCapture.SetCapacity"/> takes: 2, 4, 8, 16 and 32 MB.</summary>
    public static IReadOnlyList<int> Capacities { get; } = [2 * Megabyte, 4 * Megabyte, DefaultCapacity, 16 * Megabyte, 32 * Megabyte];
}

/// <summary>
/// The most recent <c>_BLE_IO</c> lines of <see cref="LinkLog"/>, kept in
/// memory while the switch is on. The lines are those of every session, with
/// any device. Each line is kept as the text of one line of a log file: the
/// time in <see cref="IoLine.TimeFormat"/>, a space, <see
/// cref="IoLine.Text"/>, and a line feed. <c>zaffre trace</c> reads a file
/// of such lines.
///
/// The capacity is a byte count of that text, so the file that <see
/// cref="Export"/> returns is never longer than the capacity. A line that
/// would take the total over the capacity is added after the oldest lines
/// are dropped, whole, until it fits.
///
/// It writes no file, and what it holds is gone when the program ends. The
/// switch is on and the capacity is <see
/// cref="LinkCaptureState.DefaultCapacity"/> from the time it is created,
/// until a program sets them.
/// </summary>
public interface ILinkCapture : IObservableService<LinkCaptureState>
{
    /// <summary>
    /// Turns the capture on or off. While it is on, <see
    /// cref="BlueConnectOptions.LogPlaintext"/> is true, so that the lines
    /// include each request and response as plaintext, and while it is off
    /// the flag is false. <see cref="SecurePeripheral"/> reads the flag when
    /// a session is created, so a session that is open when the switch
    /// changes keeps the setting it was created with. Turning the capture
    /// off keeps the lines it holds.
    /// </summary>
    void SetEnabled(bool enabled);

    /// <summary>
    /// Sets the capacity to one of <see cref="LinkCaptureState.Capacities"/>,
    /// and throws <see cref="ArgumentOutOfRangeException"/> for any other
    /// value. A capacity below what is held drops the oldest lines until the
    /// rest fits.
    /// </summary>
    void SetCapacity(int capacity);

    /// <summary>Drops every line.</summary>
    void Clear();

    /// <summary>Returns the text of every line held, oldest first.</summary>
    byte[] Export();
}
