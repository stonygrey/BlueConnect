// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Security;
using System.Text;

namespace Zaffre.Signal;

/// <summary>
/// One line of the signal strength graph. <paramref name="Slot"/> is the
/// line's colour from <see cref="RssiColours"/>, or null for a grey line.
/// </summary>
public sealed record RssiSeries(int? Slot, IReadOnlyList<RssiReading> Readings);

/// <summary>
/// Draws the signal strength graph of the device list page as SVG text:
/// one line for each device over the last <see cref="RssiHistory.Window"/>,
/// on a fixed scale from <see cref="Weakest"/> to <see cref="Strongest"/>.
/// Every device is drawn. A room can hold twenty devices and there are
/// eight colours that can be told apart, so a line is grey until the user
/// colours it from the list. The graph prints no device names. The marker
/// in a device's row of the list has the colour of its line, and a name at
/// the end of a line would move with every reading. The graph has no file
/// form and is not shared.
/// </summary>
public static class RssiSvg
{
    /// <summary>The bottom of the scale, in dBm. A weaker reading is drawn on the baseline.</summary>
    public const int Weakest = -100;

    /// <summary>The top of the scale, in dBm. A stronger reading is drawn at the top.</summary>
    public const int Strongest = -30;

    // The layout, in SVG units from the top left corner. The labels of
    // the vertical axis end at Gutter and the plot starts at Left. Right
    // is room for the disc at the end of a coloured line.
    private const double Gutter = 30;
    private const double Left = 38;
    private const double PlotWidth = 290;
    private const double Right = 8;
    private const double PlotTop = 8;
    private const double PlotHeight = 140;
    private const double LabelBase = PlotTop + PlotHeight + 15;
    private const double Width = Left + PlotWidth + Right;
    private const double Height = LabelBase + 5;

    private const string Surface = "var(--mud-palette-surface)";
    private const string SecondaryInk = "var(--mud-palette-text-secondary)";
    private const string Grid = "var(--mud-palette-lines-default)";
    private const string Axis = "var(--mud-palette-lines-inputs)";

    /// <summary>
    /// The graph at <paramref name="now"/>, as an <c>svg</c> element as wide
    /// as its container. The grey lines are drawn first and the coloured
    /// lines over them, each on a wider line of the surface colour that
    /// separates it from the lines it crosses.
    /// </summary>
    public static string Page(IReadOnlyList<RssiSeries> series, DateTimeOffset now)
    {
        var svg = new StringBuilder();
        var summary = $"Signal strength of {series.Count} {(series.Count == 1 ? "device" : "devices")} over the last {RssiHistory.Window.TotalSeconds:F0} seconds";
        svg.Append(Invariant($"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {N(Width)} {N(Height)}\" width=\"100%\" role=\"img\" aria-label=\"{summary}\" font-family=\"Roboto, Helvetica, Arial, sans-serif\" style=\"display:block\">"));

        for (var dbm = Weakest; dbm < Strongest; dbm += 20)
        {
            var y = Y(dbm);
            svg.Append(Invariant($"<line x1=\"{N(Left)}\" y1=\"{N(y)}\" x2=\"{N(Left + PlotWidth)}\" y2=\"{N(y)}\" style=\"stroke:{(dbm == Weakest ? Axis : Grid)};stroke-width:1\"/>"));
            Text(svg, Gutter, y + 4, "end", SecondaryInk, dbm.ToString(CultureInfo.InvariantCulture));
        }

        Text(svg, Left, LabelBase, "start", SecondaryInk, $"{RssiHistory.Window.TotalSeconds:F0} s ago");
        Text(svg, Left + (PlotWidth / 2), LabelBase, "middle", SecondaryInk, $"{RssiHistory.Window.TotalSeconds / 2:F0} s");
        Text(svg, Left + PlotWidth, LabelBase, "end", SecondaryInk, "now");

        var grey = new StringBuilder();
        foreach (var line in series)
        {
            if (line.Slot is null)
            {
                grey.Append(Path(line.Readings, now));
            }
        }

        if (grey.Length > 0)
        {
            svg.Append(Invariant($"<path d=\"{grey}\" style=\"fill:none;stroke:{SecondaryInk};stroke-opacity:0.55;stroke-width:1;stroke-linejoin:round;stroke-linecap:round\"/>"));
        }

        // The disc at the end of a coloured line marks its latest reading.
        // The discs are drawn after every line, so no line covers one.
        var ends = new StringBuilder();
        foreach (var line in series)
        {
            if (line.Slot is not { } slot || line.Readings.Count == 0)
            {
                continue;
            }

            var colour = Invariant($"var(--vg-series-{slot + 1})");
            var path = Path(line.Readings, now);
            svg.Append(Invariant($"<path d=\"{path}\" style=\"fill:none;stroke:{Surface};stroke-width:5;stroke-linejoin:round;stroke-linecap:round\"/>"));
            svg.Append(Invariant($"<path d=\"{path}\" style=\"fill:none;stroke:{colour};stroke-width:2;stroke-linejoin:round;stroke-linecap:round\"/>"));
            var last = line.Readings[^1];
            ends.Append(Invariant($"<circle cx=\"{N(X(last.At, now))}\" cy=\"{N(Y(last.Dbm))}\" r=\"5\" style=\"fill:{colour};stroke:{Surface};stroke-width:2\"/>"));
        }

        svg.Append(ends).Append("</svg>");
        return svg.ToString();
    }

    private static string Path(IReadOnlyList<RssiReading> readings, DateTimeOffset now)
    {
        var path = new StringBuilder();
        foreach (var reading in readings)
        {
            path.Append(path.Length == 0 ? 'M' : 'L').Append(N(X(reading.At, now))).Append(' ').Append(N(Y(reading.Dbm)));
        }

        // A device with one reading gets a line of no length, which the round line cap draws as a dot.
        if (readings.Count == 1)
        {
            path.Append('L').Append(N(X(readings[0].At, now))).Append(' ').Append(N(Y(readings[0].Dbm)));
        }

        return path.ToString();
    }

    private static double X(DateTimeOffset at, DateTimeOffset now)
        => Left + (Math.Clamp(1 - ((now - at) / RssiHistory.Window), 0, 1) * PlotWidth);

    private static double Y(int dbm)
        => PlotTop + ((Strongest - Math.Clamp(dbm, Weakest, Strongest)) / (double)(Strongest - Weakest) * PlotHeight);

    private static void Text(StringBuilder svg, double x, double y, string anchor, string colour, string text)
        => svg.Append(Invariant($"<text x=\"{N(x)}\" y=\"{N(y)}\" text-anchor=\"{anchor}\" font-size=\"11\" style=\"fill:{colour}\">{SecurityElement.Escape(text)}</text>"));

    private static string N(double value) => value.ToString("0.#", CultureInfo.InvariantCulture);

    private static string Invariant(FormattableString text) => FormattableString.Invariant(text);
}
