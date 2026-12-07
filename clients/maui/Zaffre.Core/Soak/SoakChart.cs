// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Collections.Immutable;

using Zaffre.Services.Abstractions;

namespace Zaffre.Soak;

/// <summary>The two graphs of the soak page.</summary>
public enum SoakView
{
    /// <summary>Connect time against the cycle number, with the failed cycles marked under it.</summary>
    OverTheRun,

    /// <summary>How many cycles had a connect time in each band of milliseconds.</summary>
    Distribution,
}

/// <summary>
/// One point of the graph of connect time against the cycle number. It is
/// one cycle while the run has no more cycles than the graph has columns.
/// In a longer run it is several cycles in a row, and
/// <paramref name="ConnectTime"/> is the longest of theirs.
/// </summary>
public readonly record struct SoakColumn(
    int FirstCycle,
    int LastCycle,
    DateTime Started,
    TimeSpan? ConnectTime,
    int ConnectionFailures,
    int CommandFailures);

/// <summary>
/// The connect times of a run counted into bands of
/// <paramref name="BandWidth"/> milliseconds. The first band starts at
/// <paramref name="LowerBound"/>. <paramref name="Counts"/> is empty when no
/// cycle of the run has a connect time.
/// </summary>
public sealed record SoakHistogram(int LowerBound, int BandWidth, ImmutableArray<int> Counts);

/// <summary>
/// The arithmetic behind the two graphs of the soak page. It has no state
/// and draws nothing. <see cref="SoakSvg"/> draws from what it returns.
/// </summary>
public static class SoakChart
{
    /// <summary>
    /// The samples as at most <paramref name="limit"/> columns, in cycle
    /// order. A run of more cycles than that is divided into
    /// <paramref name="limit"/> groups of neighbouring cycles. A column
    /// keeps the longest connect time of its group, because a slow
    /// connection is what the graph is read for, and it keeps the count of
    /// each kind of failure.
    /// </summary>
    public static IReadOnlyList<SoakColumn> Columns(IReadOnlyList<SoakSample> samples, int limit)
    {
        ArgumentOutOfRangeException.ThrowIfLessThan(limit, 1);

        var count = samples.Count;
        var columns = new SoakColumn[Math.Min(count, limit)];
        var index = 0;
        foreach (var sample in samples)
        {
            var column = ColumnOf(index, count, limit);
            var connectionFailures = sample.Result == SoakResult.ConnectionFailed ? 1 : 0;
            var commandFailures = sample.Result == SoakResult.CommandFailed ? 1 : 0;
            var current = columns[column];
            columns[column] = current.FirstCycle == 0
                ? new SoakColumn(sample.Cycle, sample.Cycle, sample.Started, sample.ConnectTime, connectionFailures, commandFailures)
                : current with
                {
                    LastCycle = sample.Cycle,
                    ConnectTime = Longer(current.ConnectTime, sample.ConnectTime),
                    ConnectionFailures = current.ConnectionFailures + connectionFailures,
                    CommandFailures = current.CommandFailures + commandFailures,
                };
            index++;
        }

        return columns;
    }

    /// <summary>The column that holds the sample at <paramref name="index"/> of <paramref name="count"/> samples.</summary>
    public static int ColumnOf(int index, int count, int limit)
        => count <= limit ? index : (int)((long)index * limit / count);

    /// <summary>
    /// The gridlines of a vertical axis that reaches
    /// <paramref name="largest"/>: the distance between them from
    /// <see cref="Step"/>, and how many of them are above zero, which is
    /// <paramref name="most"/> or fewer. The count varies so that the
    /// largest value is in the top third of the axis or higher. An axis
    /// has one gridline above zero when <paramref name="largest"/> is 0.
    /// </summary>
    public static (int Step, int Divisions) Axis(double largest, int smallest, int most = 5)
    {
        var step = Step(largest, smallest, most);
        return (step, Math.Max(1, (int)Math.Ceiling(largest / step)));
    }

    /// <summary>
    /// The gridlines of the histogram's count axis, from
    /// <see cref="Axis"/>. The count of the tallest bar is printed above
    /// that bar and is <paramref name="countRoom"/> high on a plot
    /// <paramref name="plotHeight"/> high. The axis is the one for a bar
    /// that much taller than <paramref name="tallest"/>, so the count is
    /// under the top gridline.
    /// </summary>
    public static (int Step, int Divisions) CountAxis(int tallest, double plotHeight, double countRoom)
        => Axis(tallest * plotHeight / (plotHeight - countRoom), smallest: 1);

    /// <summary>
    /// The distance between the gridlines of an axis that reaches
    /// <paramref name="largest"/> with <paramref name="divisions"/> of
    /// them above zero or fewer. It is the first value of
    /// <paramref name="smallest"/> times 1, 2, 5, 10, 20, 50 and so on that
    /// is large enough.
    /// </summary>
    public static int Step(double largest, int smallest, int divisions = 4)
    {
        var step = smallest;
        for (var doublings = 0; (long)step * divisions < largest; doublings++)
        {
            // From a value that starts with 2, the next is 5, which is 2.5 times it.
            step = doublings % 3 == 1 ? step * 5 / 2 : step * 2;
        }

        return step;
    }

    /// <summary>
    /// The connect times in at most <paramref name="limit"/> bands. The band
    /// width is the smallest of 10, 20, 50, 100 ms and so on that covers the
    /// shortest and the longest time in that many bands. A time on the
    /// boundary of two bands is counted in the upper one.
    /// </summary>
    public static SoakHistogram Histogram(IReadOnlyList<SoakSample> samples, int limit = 12)
    {
        ArgumentOutOfRangeException.ThrowIfLessThan(limit, 1);

        var times = new List<double>(samples.Count);
        foreach (var sample in samples)
        {
            if (sample.ConnectTime is { } time)
            {
                times.Add(time.TotalMilliseconds);
            }
        }

        if (times.Count == 0)
        {
            return new SoakHistogram(0, 0, []);
        }

        var shortest = times.Min();
        var longest = times.Max();
        var width = 10;
        for (var doublings = 0; Band(longest, width) - Band(shortest, width) + 1 > limit; doublings++)
        {
            width = doublings % 3 == 1 ? width * 5 / 2 : width * 2;
        }

        var first = Band(shortest, width);
        var counts = new int[Band(longest, width) - first + 1];
        foreach (var time in times)
        {
            counts[Band(time, width) - first]++;
        }

        return new SoakHistogram(first * width, width, [.. counts]);
    }

    private static int Band(double milliseconds, int width) => (int)(milliseconds / width);

    private static TimeSpan? Longer(TimeSpan? a, TimeSpan? b)
        => a is null ? b : b is null ? a : a.Value >= b.Value ? a : b;
}
