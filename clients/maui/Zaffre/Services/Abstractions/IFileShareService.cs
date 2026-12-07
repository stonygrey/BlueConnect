// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace Zaffre.Services.Abstractions;

/// <summary>Shows the platform's share sheet.</summary>
public interface IFileShareService
{
    /// <summary>Writes the bytes to the app's cache folder and offers the file to other apps.</summary>
    Task Share(string name, byte[] data, CancellationToken cancellationToken = default);
}
