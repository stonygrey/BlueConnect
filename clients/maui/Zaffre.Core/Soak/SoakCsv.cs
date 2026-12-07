// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Text;

using Zaffre.Services.Abstractions;

namespace Zaffre.Soak;

/// <summary>
/// The samples of a soak run as a CSV file, which the soak page shares.
/// </summary>
public static class SoakCsv
{
    /// <summary>The first line of the file.</summary>
    public const string Header = "cycle,started,connect_ms,result";

    /// <summary>
    /// One line for each sample after <see cref="Header"/>, for example
    /// <c>47,2026-12-01T21:06:08.412-08:00,1640.2,passed</c>. The start
    /// time is local time with its offset from UTC. <c>connect_ms</c> is
    /// empty for a cycle that failed before its connection was made. The
    /// result is <c>passed</c>, <c>connection_failed</c>, or
    /// <c>command_failed</c>. Numbers and dates are written in the
    /// invariant culture, so the file does not depend on the phone's region.
    /// </summary>
    public static string Write(IEnumerable<SoakSample> samples)
    {
        var text = new StringBuilder(Header).Append('\n');
        foreach (var sample in samples)
        {
            text.Append(sample.Cycle.ToString(CultureInfo.InvariantCulture)).Append(',')
                .Append(sample.Started.ToString("yyyy-MM-dd'T'HH:mm:ss.fffK", CultureInfo.InvariantCulture)).Append(',')
                .Append(sample.ConnectTime?.TotalMilliseconds.ToString("F1", CultureInfo.InvariantCulture)).Append(',')
                .Append(ResultText(sample.Result)).Append('\n');
        }

        return text.ToString();
    }

    private static string ResultText(SoakResult result) => result switch
    {
        SoakResult.Passed => "passed",
        SoakResult.ConnectionFailed => "connection_failed",
        SoakResult.CommandFailed => "command_failed",
        _ => throw new ArgumentOutOfRangeException(nameof(result)),
    };
}
