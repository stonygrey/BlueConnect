// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace Zaffre.Services.Abstractions;

/// <summary>
/// Keeps the switch and the capacity of <see cref="ILinkCapture"/> from one
/// run of the app to the next. It keeps none of the lines.
/// </summary>
public interface ILinkLogSettings
{
    /// <summary>
    /// Gives <see cref="ILinkCapture"/> the switch and the capacity that the
    /// last run stored, and stores each change that is made to them after
    /// that. With nothing stored, as on a first run, the capture keeps what
    /// it was created with, which is on and 8 MB. It is called once, when
    /// the app starts, before a session can be opened, so that the first
    /// session is created with the plaintext flag the switch gives.
    /// </summary>
    void Restore();
}
