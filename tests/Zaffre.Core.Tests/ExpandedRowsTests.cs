// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Zaffre.Advertising;

namespace Zaffre.Core.Tests;

/// <summary><see cref="ExpandedRows"/>, the expanded rows of the device list.</summary>
public class ExpandedRowsTests
{
    [Fact]
    public void ToggleExpandsAndCollapsesOneRow()
    {
        var rows = ExpandedRows.Empty.Toggle("A1");
        Assert.True(rows.Contains("A1"));
        Assert.False(rows.Contains("B2"));

        rows = rows.Toggle("A1");
        Assert.False(rows.Contains("A1"));
        Assert.Empty(rows.Ids);
    }

    [Fact]
    public void TwoRowsCanBeExpandedAtOnce()
    {
        var rows = ExpandedRows.Empty.Toggle("A1").Toggle("B2");
        Assert.Equal(["A1", "B2"], rows.Ids.Order());

        // Collapsing one row leaves the other expanded.
        rows = rows.Toggle("A1");
        Assert.Equal(["B2"], rows.Ids);
    }
}
