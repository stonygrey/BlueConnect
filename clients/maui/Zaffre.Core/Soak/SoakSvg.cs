// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Security;
using System.Text;

using Zaffre.Services.Abstractions;

namespace Zaffre.Soak;

/// <summary>
/// The colours of a soak graph, each a CSS colour value. Every colour is
/// written in a <c>style</c> attribute, because an SVG presentation
/// attribute such as <c>stroke</c> does not accept <c>var()</c>.
/// </summary>
public sealed record SoakPalette(
    string Surface,
    string Ink,
    string SecondaryInk,
    string Grid,
    string Axis,
    string Strip,
    string Line,
    string ConnectionFailed,
    string CommandFailed)
{
    /// <summary>
    /// MudBlazor's palette variables. The graph on the soak page then has
    /// the colours of the light or the dark theme, whichever the page has.
    /// </summary>
    public static SoakPalette Page { get; } = new(
        Surface: "var(--mud-palette-surface)",
        Ink: "var(--mud-palette-text-primary)",
        SecondaryInk: "var(--mud-palette-text-secondary)",
        Grid: "var(--mud-palette-lines-default)",
        Axis: "var(--mud-palette-lines-inputs)",
        Strip: "var(--mud-palette-action-default-hover)",
        Line: "var(--mud-palette-primary)",
        ConnectionFailed: "var(--mud-palette-error)",
        CommandFailed: "var(--mud-palette-warning)");

    /// <summary>
    /// Fixed colours on white for a shared file, which is opened outside
    /// the app and has no theme. The line is the app's light primary colour.
    /// </summary>
    public static SoakPalette File { get; } = new(
        Surface: "#ffffff",
        Ink: "#212121",
        SecondaryInk: "#616161",
        Grid: "#e0e0e0",
        Axis: "#9e9e9e",
        Strip: "#f5f5f5",
        Line: "#0014a8",
        ConnectionFailed: "#c62828",
        CommandFailed: "#e65100");
}

/// <summary>
/// A graph for the soak page. <paramref name="Svg"/> is an <c>svg</c>
/// element as wide as its container. <paramref name="Caption"/> says what
/// is drawn, and <paramref name="Note"/> says which cycles are left out,
/// when some are. <paramref name="Columns"/> is how many points the graph
/// of <see cref="SoakView.OverTheRun"/> has, and it is 0 for the other
/// view. The four plot values are the plot area's position and size in
/// percent of the image, so that the page can lay one tap target for each
/// column over the plot without measuring it.
/// </summary>
public sealed record SoakChartImage(
    string Svg,
    string Caption,
    string? Note,
    int Columns,
    double PlotLeft,
    double PlotTop,
    double PlotWidth,
    double PlotHeight);

/// <summary>
/// Draws the two soak graphs as SVG text. The soak page shows what
/// <see cref="Page"/> returns, and shares what <see cref="File"/> returns,
/// so one drawing serves both. SVG is the shared image format of this app
/// because the page is a web view: the drawing is already SVG, and a PNG
/// would need a script in the page to convert it.
/// </summary>
public static class SoakSvg
{
    /// <summary>How many points the page's graph has at most. Its plot is 272 units wide, so points are 2 apart or more.</summary>
    public const int PageColumns = 136;

    /// <summary>How many points the shared image's graph has at most, on a plot 600 units wide.</summary>
    public const int FileColumns = 300;

    private const double PagePlotWidth = 272;
    private const double FilePlotWidth = 600;

    // The layout of a graph, in SVG units from its top left corner. The
    // labels of the vertical axis end at Gutter, and the plot starts at Left.
    // Right is half the width of "100,000", which the distribution prints
    // centred on the plot's right edge.
    private const double Gutter = 44;
    private const double Left = 52;
    private const double Right = 20;
    private const double PlotTop = 16;
    private const double PlotHeight = 140;
    private const double StripTop = PlotTop + PlotHeight + 5;
    private const double StripHeight = 20;
    private const double LabelBase = StripTop + StripHeight + 15;
    private const double LegendMiddle = LabelBase + 18;
    private const double Height = LegendMiddle + 12;

    // The count of the distribution's tallest bar is 11-unit text in a
    // rectangle 14 high that starts 1 above the bar. CountRoom is the least
    // height between that bar and the top gridline. SVG text is not measured
    // here, so the rectangle's width is worked out from DigitWidth and
    // CommaWidth, the widest that the fonts of Font draw the two at that size.
    private const double CountRoom = 18;
    private const double DigitWidth = 6.3;
    private const double CommaWidth = 3.1;

    private const string Font = "Roboto, Helvetica, Arial, sans-serif";

    /// <summary>
    /// The graph of <paramref name="view"/> for the soak page.
    /// <paramref name="selected"/> is the column the user tapped, and the
    /// graph marks it and prints its cycle, time, and outcome beside it.
    /// </summary>
    public static SoakChartImage Page(IReadOnlyList<SoakSample> samples, SoakView view, int? selected = null)
    {
        var width = Left + PagePlotWidth + Right;
        var svg = new StringBuilder();
        svg.Append(Invariant($"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {N(width)} {N(Height)}\" width=\"100%\" role=\"img\" aria-label=\"{Escape(Summary(samples))}\" font-family=\"{Font}\" style=\"display:block\">"));
        var drawing = new Drawing(svg, SoakPalette.Page, PagePlotWidth);
        var (columns, caption, note) = drawing.Draw(samples, view, selected, PageColumns);
        svg.Append("</svg>");

        return new SoakChartImage(
            svg.ToString(),
            caption,
            note,
            columns,
            PlotLeft: Left / width * 100,
            PlotTop: PlotTop / Height * 100,
            PlotWidth: PagePlotWidth / width * 100,
            PlotHeight: PlotHeight / Height * 100);
    }

    /// <summary>
    /// A complete SVG document of the run for sharing: the device's name,
    /// the start time, and the totals above the graph of
    /// <paramref name="view"/>, on a white background.
    /// <paramref name="device"/> is the name the soak page shows. A registered
    /// device advertises the bare device name without its serial number, so
    /// <see cref="ConnectionTestState.DeviceName"/> does not identify it.
    /// </summary>
    public static string File(string device, ConnectionTestState state, SoakView view)
    {
        const double margin = 20;
        const double header = 92;
        var palette = SoakPalette.File;
        var samples = state.Samples;
        var width = margin + Left + FilePlotWidth + Right + margin;
        var height = header + Height + margin;

        var body = new StringBuilder();
        var drawing = new Drawing(body, palette, FilePlotWidth);
        var (_, caption, note) = drawing.Draw(samples, view, selected: null, FileColumns);

        var svg = new StringBuilder("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
        svg.Append(Invariant($"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {N(width)} {N(height)}\" width=\"{N(width)}\" height=\"{N(height)}\" font-family=\"{Font}\">"));
        svg.Append(Invariant($"<rect width=\"{N(width)}\" height=\"{N(height)}\" style=\"fill:{palette.Surface}\"/>"));
        svg.Append(Invariant($"<text x=\"{N(margin)}\" y=\"30\" font-size=\"16\" font-weight=\"500\" style=\"fill:{palette.Ink}\">Soak test: connect time</text>"));
        var started = state.StartTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);
        HeaderLine(svg, palette, margin, 50, $"{device}, started {started}");
        HeaderLine(svg, palette, margin, 66, Summary(samples));
        HeaderLine(svg, palette, margin, 82, note is null ? caption : $"{caption}. {note}");
        svg.Append(Invariant($"<g transform=\"translate({N(margin)},{N(header)})\">")).Append(body).Append("</g></svg>\n");

        return svg.ToString();
    }

    /// <summary>
    /// The run in one sentence, for example "80 cycles, connect time 601 to
    /// 1,640 ms, 2 connection failures, 1 command failure". It is the
    /// accessible name of the page's graph and a line of the shared image.
    /// </summary>
    public static string Summary(IReadOnlyList<SoakSample> samples)
    {
        var connectionFailures = 0;
        var commandFailures = 0;
        TimeSpan? shortest = null;
        TimeSpan? longest = null;
        foreach (var sample in samples)
        {
            connectionFailures += sample.Result == SoakResult.ConnectionFailed ? 1 : 0;
            commandFailures += sample.Result == SoakResult.CommandFailed ? 1 : 0;
            if (sample.ConnectTime is { } time)
            {
                shortest = shortest is null || time < shortest ? time : shortest;
                longest = longest is null || time > longest ? time : longest;
            }
        }

        var times = shortest is null ? "no connect time" : $"connect time {Milliseconds(shortest.Value)} to {Milliseconds(longest!.Value)} ms";
        return $"{Count(samples.Count, "cycle")}, {times}, {Count(connectionFailures, "connection failure")}, {Count(commandFailures, "command failure")}";
    }

    private static void HeaderLine(StringBuilder svg, SoakPalette palette, double x, double y, string text)
        => svg.Append(Invariant($"<text x=\"{N(x)}\" y=\"{N(y)}\" font-size=\"12\" style=\"fill:{palette.SecondaryInk}\">{Escape(text)}</text>"));

    private static string Count(int count, string noun) => $"{count.ToString("N0", CultureInfo.InvariantCulture)} {noun}{(count == 1 ? "" : "s")}";

    private static string Milliseconds(TimeSpan time) => time.TotalMilliseconds.ToString("N0", CultureInfo.InvariantCulture);

    private static string N(double value) => value.ToString("0.#", CultureInfo.InvariantCulture);

    private static string Escape(string text) => SecurityElement.Escape(text) ?? string.Empty;

    private static string Invariant(FormattableString text) => FormattableString.Invariant(text);

    /// <summary>Appends the elements of one graph to <paramref name="svg"/>, in the colours of <paramref name="palette"/>, on a plot <paramref name="plotWidth"/> wide.</summary>
    private sealed class Drawing(StringBuilder svg, SoakPalette palette, double plotWidth)
    {
        public (int Columns, string Caption, string? Note) Draw(IReadOnlyList<SoakSample> samples, SoakView view, int? selected, int limit)
            => view == SoakView.Distribution ? Distribution(samples) : OverTheRun(samples, selected, limit);

        private (int, string, string?) OverTheRun(IReadOnlyList<SoakSample> samples, int? selected, int limit)
        {
            var columns = SoakChart.Columns(samples, limit);
            var longest = 0.0;
            foreach (var column in columns)
            {
                longest = Math.Max(longest, column.ConnectTime?.TotalMilliseconds ?? 0);
            }

            var (step, divisions) = SoakChart.Axis(longest, smallest: 10);
            VerticalAxis(step, divisions);

            Rect(Left, StripTop, plotWidth, StripHeight, 4, $"fill:{palette.Strip}");
            Text(Gutter, StripTop + 14, "end", palette.SecondaryInk, "Failed");
            Text(Gutter, LabelBase, "end", palette.SecondaryInk, "Cycle");
            CycleLabels(samples.Count, columns.Count, limit);

            double X(int column) => Left + ((column + 0.5) * plotWidth / columns.Count);
            double Y(TimeSpan time) => PlotTop + PlotHeight - (time.TotalMilliseconds / (step * divisions) * PlotHeight);

            var marked = selected is { } index && index >= 0 && index < columns.Count ? index : (int?)null;
            if (marked is { } hairline)
            {
                Line(X(hairline), PlotTop, X(hairline), PlotTop + PlotHeight, palette.SecondaryInk);
            }

            // One sub-path for each unbroken run of columns that have a
            // connect time. A run of one column is a line of no length,
            // which the round line cap draws as a dot.
            var path = new StringBuilder();
            var penDown = false;
            for (var column = 0; column < columns.Count; column++)
            {
                if (columns[column].ConnectTime is not { } time)
                {
                    penDown = false;
                    continue;
                }

                var alone = !penDown && (column + 1 == columns.Count || columns[column + 1].ConnectTime is null);
                path.Append(penDown ? 'L' : 'M').Append(N(X(column))).Append(' ').Append(N(Y(time)));
                if (alone)
                {
                    path.Append('L').Append(N(X(column))).Append(' ').Append(N(Y(time)));
                }

                penDown = true;
            }

            if (path.Length > 0)
            {
                svg.Append(Invariant($"<path d=\"{path}\" style=\"fill:none;stroke:{palette.Line};stroke-width:2;stroke-linejoin:round;stroke-linecap:round\"/>"));
            }

            for (var column = 0; column < columns.Count; column++)
            {
                // The markers of neighbouring columns overlap in a run of
                // more than 22 cycles, so each has an outline in the
                // strip's colour that separates it from the one under it.
                if (columns[column].ConnectionFailures > 0)
                {
                    ConnectionMarker(X(column), StripTop + (StripHeight / 2), palette.Strip);
                }

                if (columns[column].CommandFailures > 0)
                {
                    CommandMarker(X(column), StripTop + (StripHeight / 2), palette.Strip);
                }
            }

            if (marked is { } chosen)
            {
                var column = columns[chosen];
                if (column.ConnectTime is { } time)
                {
                    svg.Append(Invariant($"<circle cx=\"{N(X(chosen))}\" cy=\"{N(Y(time))}\" r=\"5\" style=\"fill:{palette.Line};stroke:{palette.Surface};stroke-width:2\"/>"));
                }

                Callout(X(chosen), column.ConnectTime is { } at ? Y(at) : null, column);
            }

            ConnectionMarker(Left + 7, LegendMiddle, palette.Surface);
            Text(Left + 19, LegendMiddle + 4, "start", palette.SecondaryInk, "Connection failed");
            CommandMarker(Left + 137, LegendMiddle, palette.Surface);
            Text(Left + 149, LegendMiddle + 4, "start", palette.SecondaryInk, "Command failed");

            var caption = samples.Count <= limit
                ? "Milliseconds, for each cycle of the run"
                : $"Milliseconds, each point the slowest of up to {(samples.Count + limit - 1) / limit} cycles";
            return (columns.Count, caption, null);
        }

        private (int, string, string?) Distribution(IReadOnlyList<SoakSample> samples)
        {
            var histogram = SoakChart.Histogram(samples);
            var bands = histogram.Counts.Length;
            var tallest = 0;
            var counted = 0;
            foreach (var count in histogram.Counts)
            {
                tallest = Math.Max(tallest, count);
                counted += count;
            }

            var (step, divisions) = SoakChart.CountAxis(tallest, PlotHeight, CountRoom);
            VerticalAxis(step, divisions);

            // This view has no strip of failures, so the labels of the
            // horizontal axis are directly under the baseline. The axis
            // has no "ms" beside it: the first label is centred on the
            // plot's left edge and a label of three digits reaches the
            // gutter. The caption gives the unit.
            const double labelBase = PlotTop + PlotHeight + 15;

            if (bands > 0)
            {
                var band = plotWidth / bands;
                var bar = Math.Clamp(band - 4, 2, 24);
                var bottom = PlotTop + PlotHeight;
                var labelled = false;
                for (var index = 0; index < bands; index++)
                {
                    var count = histogram.Counts[index];
                    if (count == 0)
                    {
                        continue;
                    }

                    // A bar of one cycle on a tall axis would be under a unit high, so a bar is 2 or more.
                    var height = Math.Max(2, count / (double)(step * divisions) * PlotHeight);
                    var left = Left + (index * band) + ((band - bar) / 2);
                    var top = bottom - height;
                    var corner = Math.Min(4, Math.Min(height, bar / 2));
                    svg.Append(Invariant($"<path d=\"M{N(left)} {N(bottom)}V{N(top + corner)}Q{N(left)} {N(top)} {N(left + corner)} {N(top)}H{N(left + bar - corner)}Q{N(left + bar)} {N(top)} {N(left + bar)} {N(top + corner)}V{N(bottom)}Z\" style=\"fill:{palette.Line}\"/>"));

                    // The count is printed on the tallest bar only. The axis gives the others.
                    if (count == tallest && !labelled)
                    {
                        labelled = true;
                        BarCount(left + (bar / 2), top, count.ToString("N0", CultureInfo.InvariantCulture));
                    }
                }

                var every = (bands + 3) / 4;
                for (var edge = 0; edge <= bands; edge += every)
                {
                    var value = histogram.LowerBound + (edge * histogram.BandWidth);
                    Text(Left + (edge * band), labelBase, "middle", palette.SecondaryInk, value.ToString("N0", CultureInfo.InvariantCulture));
                }
            }

            var caption = bands == 0
                ? "Number of cycles in each band of connect time"
                : $"Number of cycles in each {histogram.BandWidth} ms band";
            var note = counted == samples.Count
                ? null
                : $"{counted.ToString("N0", CultureInfo.InvariantCulture)} of {Count(samples.Count, "cycle")}. A cycle that failed before it connected has no connect time.";
            return (0, caption, note);
        }

        /// <summary>
        /// The count of the tallest bar, above that bar, whose top is at
        /// <paramref name="barTop"/>. The count is centred on
        /// <paramref name="x"/>, the middle of the bar. Where that would
        /// put part of it outside the plot, it is at the plot's edge. A
        /// gridline between the bar and the top of the plot can be at the
        /// height of the count. The rectangle in the surface colour behind
        /// the count covers that part of the line.
        /// </summary>
        private void BarCount(double x, double barTop, string text)
        {
            var commas = text.Count(character => character == ',');
            var half = ((((text.Length - commas) * DigitWidth) + (commas * CommaWidth)) / 2) + 2;
            var middle = Math.Clamp(x, Left + half, Left + plotWidth - half);
            Rect(middle - half, barTop - 15, 2 * half, 14, 0, $"fill:{palette.Surface}");
            Text(middle, barTop - 4, "middle", palette.Ink, text, weight: 500);
        }

        /// <summary>The baseline, <paramref name="divisions"/> gridlines above it, and their values at the left.</summary>
        private void VerticalAxis(int step, int divisions)
        {
            for (var tick = 0; tick <= divisions; tick++)
            {
                var y = PlotTop + PlotHeight - (tick * PlotHeight / divisions);
                Line(Left, y, Left + plotWidth, y, tick == 0 ? palette.Axis : palette.Grid);
                Text(Gutter, y + 4, "end", palette.SecondaryInk, (tick * step).ToString("N0", CultureInfo.InvariantCulture));
            }
        }

        /// <summary>
        /// Cycle numbers under the strip: cycle 1, and up to five round
        /// numbers after it. Cycle 1 is left out when it would be closer
        /// than 24 units to the first round number.
        /// </summary>
        private void CycleLabels(int count, int columns, int limit)
        {
            if (count == 0)
            {
                return;
            }

            double X(int cycle) => Left + ((SoakChart.ColumnOf(cycle - 1, count, limit) + 0.5) * plotWidth / columns);

            var step = SoakChart.Step(count, smallest: 1, divisions: 5);
            if (step > 1 && (step > count || X(step) - X(1) >= 24))
            {
                Text(X(1), LabelBase, "middle", palette.SecondaryInk, "1");
            }

            for (var cycle = step; cycle <= count; cycle += step)
            {
                Text(X(cycle), LabelBase, "middle", palette.SecondaryInk, cycle.ToString("N0", CultureInfo.InvariantCulture));
            }
        }

        /// <summary>
        /// The box beside the selected column. Its first line is the cycle
        /// and its start time, or the range of cycles in a long run. Its
        /// second line is the connect time and the failures. The box is at
        /// the top of the plot, or at the bottom when the column's point,
        /// at <paramref name="y"/>, is in the part of the plot that the box
        /// covers at the top.
        /// </summary>
        private void Callout(double x, double? y, SoakColumn column)
        {
            const double width = 168;
            const double height = 38;
            var left = x > Left + (plotWidth / 2) ? x - 8 - width : x + 8;
            left = Math.Clamp(left, Left, Left + plotWidth - width);
            var top = y < PlotTop + 2 + height + 8 ? PlotTop + PlotHeight - height - 2 : PlotTop + 2;

            var single = column.FirstCycle == column.LastCycle;
            var first = single
                ? $"Cycle {column.FirstCycle.ToString("N0", CultureInfo.InvariantCulture)} at {column.Started.ToString("HH:mm:ss", CultureInfo.InvariantCulture)}"
                : $"Cycles {column.FirstCycle.ToString("N0", CultureInfo.InvariantCulture)} to {column.LastCycle.ToString("N0", CultureInfo.InvariantCulture)}";

            var parts = new List<string>();
            if (column.ConnectTime is { } time)
            {
                parts.Add($"{(single ? "" : "slowest ")}{Milliseconds(time)} ms");
            }

            if (single)
            {
                if (column.ConnectionFailures > 0)
                {
                    parts.Add("connection failed");
                }

                if (column.CommandFailures > 0)
                {
                    parts.Add("command failed");
                }
            }
            else if (column.ConnectionFailures + column.CommandFailures > 0)
            {
                parts.Add($"{column.ConnectionFailures + column.CommandFailures} failed");
            }

            Rect(left, top, width, height, 6, $"fill:{palette.Surface};stroke:{palette.Axis};stroke-width:1");
            Text(left + 8, top + 15, "start", palette.SecondaryInk, first);
            Text(left + 8, top + 30, "start", palette.Ink, string.Join(", ", parts), weight: 500);
        }

        /// <summary>A disc with a cross, 12 units across, for a cycle whose connection failed. <paramref name="outline"/> is the colour behind it.</summary>
        private void ConnectionMarker(double x, double y, string outline)
        {
            svg.Append(Invariant($"<circle cx=\"{N(x)}\" cy=\"{N(y)}\" r=\"6\" style=\"fill:{palette.ConnectionFailed};stroke:{outline};stroke-width:1.5\"/>"));
            svg.Append(Invariant($"<path d=\"M{N(x - 2.4)} {N(y - 2.4)}l4.8 4.8M{N(x + 2.4)} {N(y - 2.4)}l-4.8 4.8\" style=\"fill:none;stroke:{palette.Surface};stroke-width:1.6;stroke-linecap:round\"/>"));
        }

        /// <summary>A triangle for a cycle whose command failed. The two markers differ in shape, so they can be told apart without their colours.</summary>
        private void CommandMarker(double x, double y, string outline)
            => svg.Append(Invariant($"<path d=\"M{N(x)} {N(y - 5.8)}L{N(x + 6.4)} {N(y + 5.6)}H{N(x - 6.4)}Z\" style=\"fill:{palette.CommandFailed};stroke:{outline};stroke-width:1.5;stroke-linejoin:round\"/>"));

        private void Line(double x1, double y1, double x2, double y2, string colour)
            => svg.Append(Invariant($"<line x1=\"{N(x1)}\" y1=\"{N(y1)}\" x2=\"{N(x2)}\" y2=\"{N(y2)}\" style=\"stroke:{colour};stroke-width:1\"/>"));

        private void Rect(double x, double y, double width, double height, double corner, string style)
            => svg.Append(Invariant($"<rect x=\"{N(x)}\" y=\"{N(y)}\" width=\"{N(width)}\" height=\"{N(height)}\" rx=\"{N(corner)}\" style=\"{style}\"/>"));

        private void Text(double x, double y, string anchor, string colour, string text, int weight = 400)
            => svg.Append(Invariant($"<text x=\"{N(x)}\" y=\"{N(y)}\" text-anchor=\"{anchor}\" font-size=\"11\" font-weight=\"{weight}\" style=\"fill:{colour}\">{Escape(text)}</text>"));
    }
}
