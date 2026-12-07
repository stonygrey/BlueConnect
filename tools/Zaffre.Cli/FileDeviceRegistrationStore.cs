// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Text.Json;
using System.Text.Json.Serialization;

using Zaffre.Services.Abstractions;

namespace Zaffre.Cli;

/// <summary>
/// Keeps the tool's identities and registrations in one JSON file,
/// <c>store.json</c> in the tool's data folder. The file holds private keys.
/// On macOS it is created readable and writable by its owner only. On Windows
/// it has the permissions of the user's profile folder.
/// </summary>
internal sealed class FileDeviceRegistrationStore : IDeviceRegistrationStore
{
    private readonly string _path;
    private readonly object _gate = new();
    private Dictionary<string, string>? _values;

    public FileDeviceRegistrationStore(DataFolder folder)
    {
        Directory.CreateDirectory(folder.Path);
        _path = Path.Combine(folder.Path, "store.json");
    }

    public Task<string?> GetAsync(string key)
    {
        lock (_gate)
        {
            return Task.FromResult(Load().GetValueOrDefault(key));
        }
    }

    public Task SetAsync(string key, string value)
    {
        lock (_gate)
        {
            Load()[key] = value;
            Save();
        }

        return Task.CompletedTask;
    }

    public void Remove(string key)
    {
        lock (_gate)
        {
            if (Load().Remove(key))
            {
                Save();
            }
        }
    }

    private Dictionary<string, string> Load()
        => _values ??= File.Exists(_path)
            ? JsonSerializer.Deserialize(File.ReadAllText(_path), StoreContext.Default.DictionaryStringString) ?? []
            : [];

    private void Save()
    {
        // The new content is written beside the file and moved over it, so a
        // write that is interrupted leaves the old file whole.
        var next = _path + ".new";
        File.WriteAllText(next, JsonSerializer.Serialize(_values!, StoreContext.Default.DictionaryStringString));
        if (!OperatingSystem.IsWindows())
        {
            File.SetUnixFileMode(next, UnixFileMode.UserRead | UnixFileMode.UserWrite);
        }

        File.Move(next, _path, overwrite: true);
    }
}

[JsonSourceGenerationOptions(WriteIndented = true)]
[JsonSerializable(typeof(Dictionary<string, string>))]
internal sealed partial class StoreContext : JsonSerializerContext;
