// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Text.RegularExpressions;

using StonyGrey.BlueConnect.Core;

namespace Zaffre.Trace;

/// <summary>The three <c>_BLE_IO</c> lines of <see cref="IoLog"/>.</summary>
public enum IoKind
{
    /// <summary>One GATT write or notification: a segment header and its share of a frame.</summary>
    Segment,

    /// <summary>One frame of the link: the type byte and the body, sealed when the type is 0x02.</summary>
    Message,

    /// <summary>An encoded request or response, before sealing or after opening.</summary>
    Plain,
}

public enum IoDirection
{
    /// <summary>From the central to the peripheral.</summary>
    Write,

    /// <summary>From the peripheral to the central.</summary>
    Read,
}

/// <summary>
/// One <c>_BLE_IO</c> line of a log. <see cref="Text"/> is the line from the
/// prefix to the end of the hex, without what a logger wrote in front of it.
/// <see cref="Time"/> is null for a line of a file that does not start with a
/// time.
/// </summary>
public sealed partial record IoLine(IoKind Kind, IoDirection Direction, byte[] Bytes, DateTimeOffset? Time, string Text)
{
    /// <summary>
    /// The format of the time that starts a line of a file. It is the
    /// round-trip format of .NET, for example
    /// <c>2026-11-30T17:02:11.1081230-08:00</c>.
    /// </summary>
    public const string TimeFormat = "O";

    /// <summary>True for a line that has the <c>_BLE_IO</c> prefix, whether or not it parses.</summary>
    public static bool IsIoLine(string line) => line.Contains(IoLog.Prefix, StringComparison.Ordinal);

    /// <summary>
    /// Parses a line. Null means the line is not a <c>_BLE_IO</c> line, or it
    /// is one whose hex is not <c>len</c> bytes long, as Android's logcat
    /// leaves a line that it has cut. <paramref name="time"/> is the time of a
    /// line as it is logged. With none given, the time is read from the start
    /// of the line.
    /// </summary>
    public static IoLine? TryParse(string line, DateTimeOffset? time = null)
    {
        var match = Pattern().Match(line);
        if (!match.Success)
        {
            return null;
        }

        var hex = match.Groups["hex"].Value;
        if (!int.TryParse(match.Groups["len"].Value, NumberStyles.None, CultureInfo.InvariantCulture, out var length) || hex.Length != length * 2)
        {
            return null;
        }

        var kind = match.Groups["kind"].Value switch
        {
            "segment" => IoKind.Segment,
            "message" => IoKind.Message,
            _ => IoKind.Plain,
        };
        var direction = match.Groups["dir"].Value == "write" ? IoDirection.Write : IoDirection.Read;
        return new IoLine(kind, direction, Convert.FromHexString(hex), time ?? TimeAtStart(line.AsSpan(0, match.Index)), match.Value);
    }

    private static DateTimeOffset? TimeAtStart(ReadOnlySpan<char> before)
    {
        var end = before.IndexOf(' ');
        return end > 0 && DateTimeOffset.TryParseExact(before[..end], TimeFormat, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var time)
            ? time
            : null;
    }

    [GeneratedRegex(
        @"_BLE_IO (?<kind>message|segment|plain) (?<dir>read|write)(?: type=[0-9a-f]{2})?(?: seq=\d+)?(?: flags=[a-z+]+)? len=(?<len>\d+) hex=(?<hex>[0-9A-F]*)",
        RegexOptions.CultureInvariant)]
    private static partial Regex Pattern();
}
