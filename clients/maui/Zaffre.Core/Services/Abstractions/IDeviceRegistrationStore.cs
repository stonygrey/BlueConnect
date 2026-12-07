// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace Zaffre.Services.Abstractions;

/// <summary>
/// Where the program keeps its identities, its registrations, and the id of the
/// device it last worked with, by key. The values include private keys, so an
/// implementation uses the most protected store its platform has.
/// </summary>
public interface IDeviceRegistrationStore
{
    /// <summary>Returns the value stored under the key, or null when there is none.</summary>
    Task<string?> GetAsync(string key);

    Task SetAsync(string key, string value);

    void Remove(string key);
}

/// <summary>
/// The folder the program reads endorsement files from and writes its public
/// key files to. <c>lib/device noise-ca-sign</c> produces the endorsement
/// files.
/// </summary>
public sealed record DataFolder(string Path);
