// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace Zaffre.Services.Abstractions;

/// <summary>A file the user picked: its name and its bytes.</summary>
public sealed record PickedFile(string Name, byte[] Data);

/// <summary>Shows the platform's file picker.</summary>
public interface IFilePickService
{
    /// <summary>Returns the picked file, or null when the user closed the picker.</summary>
    Task<PickedFile?> Pick(CancellationToken cancellationToken = default);
}
