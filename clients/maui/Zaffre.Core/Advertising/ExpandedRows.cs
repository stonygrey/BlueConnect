// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Collections.Immutable;

namespace Zaffre.Advertising;

/// <summary>
/// The device ids whose rows in the device list show the advertisement
/// summary. Any number of rows can be expanded, and a row is expanded or
/// collapsed only by <see cref="Toggle"/>, so selecting a device does not
/// change this set. The set holds the scanner's device id and not the
/// platform id, because the scanner keeps a recognized device under one id
/// when its address changes.
/// </summary>
public sealed class ExpandedRows
{
    public static ExpandedRows Empty { get; } = new([]);

    private readonly ImmutableHashSet<string> _ids;

    private ExpandedRows(ImmutableHashSet<string> ids) => _ids = ids;

    /// <summary>The ids of the expanded rows.</summary>
    public IReadOnlySet<string> Ids => _ids;

    public bool Contains(string id) => _ids.Contains(id);

    /// <summary>Expands the device's row, or collapses it when it is expanded.</summary>
    public ExpandedRows Toggle(string id) => new(_ids.Contains(id) ? _ids.Remove(id) : _ids.Add(id));
}
