// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Xml.Linq;

using Zaffre.Signal;

namespace Zaffre.Core.Tests;

/// <summary>
/// <see cref="RssiHistory"/>, <see cref="RssiColours"/>, and
/// <see cref="RssiSvg"/>. Times are seconds after <see cref="Start"/>.
/// </summary>
public sealed class RssiTests
{
    private static readonly DateTimeOffset Start = new(2026, 12, 1, 21, 0, 0, TimeSpan.Zero);

    private static DateTimeOffset At(double seconds) => Start.AddSeconds(seconds);

    [Fact]
    public void A_reading_is_taken_for_each_device_once_a_second()
    {
        var history = RssiHistory.Empty
            .Add(At(0), [("a", -56, At(-0.1)), ("b", -71, At(-0.2))])
            .Add(At(0.5), [("a", -40, At(0.4))])
            .Add(At(1), [("a", -58, At(0.9)), ("b", -70, At(0.8))]);

        Assert.Equal([new RssiReading(At(0), -56), new RssiReading(At(1), -58)], history.Devices["a"]);
        Assert.Equal([new RssiReading(At(0), -71), new RssiReading(At(1), -70)], history.Devices["b"]);
        Assert.Equal(At(1), history.Taken);
    }

    [Fact]
    public void A_call_within_a_second_of_the_last_readings_returns_the_same_history()
    {
        var history = RssiHistory.Empty.Add(At(0), [("a", -56, At(0))]);

        Assert.Same(history, history.Add(At(0.9), [("a", -40, At(0.8))]));
    }

    [Fact]
    public void A_device_that_was_not_heard_since_the_last_readings_gets_no_reading()
    {
        var history = RssiHistory.Empty
            .Add(At(0), [("a", -56, At(-0.1))])
            .Add(At(1), [("a", -56, At(-0.1))]);

        Assert.Single(history.Devices["a"]);
    }

    [Fact]
    public void A_reading_older_than_the_window_is_dropped_and_a_device_with_none_left_is_not_listed()
    {
        var history = RssiHistory.Empty
            .Add(At(0), [("a", -56, At(0)), ("b", -71, At(0))])
            .Add(At(30), [("a", -57, At(30))])
            .Add(At(60.5), [("a", -58, At(60))]);

        Assert.Equal([new RssiReading(At(30), -57), new RssiReading(At(60.5), -58)], history.Devices["a"]);
        Assert.False(history.Devices.ContainsKey("b"));
    }

    [Fact]
    public void A_device_gets_the_lowest_free_colour_and_keeps_it_while_others_are_toggled()
    {
        var colours = RssiColours.Empty.Toggle("a").Toggle("b").Toggle("c");
        Assert.Equal([0, 1, 2], new[] { colours.SlotOf("a"), colours.SlotOf("b"), colours.SlotOf("c") });

        colours = colours.Toggle("a");
        Assert.Null(colours.SlotOf("a"));
        Assert.Equal(1, colours.SlotOf("b"));

        colours = colours.Toggle("d");
        Assert.Equal(0, colours.SlotOf("d"));
        Assert.Equal(2, colours.SlotOf("c"));
    }

    [Fact]
    public void A_ninth_device_takes_the_colour_of_the_device_that_was_coloured_first()
    {
        var colours = RssiColours.Empty;
        foreach (var id in new[] { "a", "b", "c", "d", "e", "f", "g", "h" })
        {
            colours = colours.Toggle(id);
        }

        colours = colours.Toggle("i");

        Assert.Null(colours.SlotOf("a"));
        Assert.Equal(0, colours.SlotOf("i"));
        Assert.Equal(1, colours.SlotOf("b"));
        Assert.Equal(7, colours.SlotOf("h"));
    }

    [Fact]
    public void The_graph_draws_grey_lines_in_one_path_and_a_coloured_line_with_a_disc_at_its_latest_reading()
    {
        // The plot is 290 wide from 38 and 140 high from 8, for 60 seconds
        // and for -30 down to -100 dBm.
        var svg = RssiSvg.Page(
            [
                new RssiSeries(0, [new RssiReading(At(0), -30), new RssiReading(At(60), -65)]),
                new RssiSeries(null, [new RssiReading(At(30), -100), new RssiReading(At(60), -120)]),
                new RssiSeries(null, [new RssiReading(At(60), -20)]),
            ],
            At(60));

        var root = XDocument.Parse(svg).Root!;
        XNamespace ns = "http://www.w3.org/2000/svg";
        var paths = root.Elements(ns + "path").Select(path => (D: path.Attribute("d")!.Value, Style: path.Attribute("style")!.Value)).ToList();

        Assert.Equal(3, paths.Count);
        Assert.Equal("M183 148L328 148M328 8L328 8", paths[0].D);
        Assert.Contains("stroke-opacity:0.55", paths[0].Style);
        Assert.Equal("M38 8L328 78", paths[1].D);
        Assert.Contains("var(--mud-palette-surface)", paths[1].Style);
        Assert.Equal("M38 8L328 78", paths[2].D);
        Assert.Contains("stroke:var(--vg-series-1)", paths[2].Style);

        var disc = Assert.Single(root.Elements(ns + "circle"));
        Assert.Equal(("328", "78"), (disc.Attribute("cx")!.Value, disc.Attribute("cy")!.Value));
        Assert.Contains("fill:var(--vg-series-1)", disc.Attribute("style")!.Value);
        Assert.Equal("Signal strength of 3 devices over the last 60 seconds", root.Attribute("aria-label")!.Value);
    }

    [Fact]
    public void The_graph_prints_the_labels_of_its_axes_and_no_device_name()
    {
        var svg = RssiSvg.Page([new RssiSeries(0, [new RssiReading(At(60), -65)])], At(60));

        XNamespace ns = "http://www.w3.org/2000/svg";
        Assert.Equal(
            ["-100", "-80", "-60", "-40", "60 s ago", "30 s", "now"],
            XDocument.Parse(svg).Root!.Elements(ns + "text").Select(text => text.Value));
    }

    [Fact]
    public void The_graph_of_no_device_is_well_formed()
        => XDocument.Parse(RssiSvg.Page([], At(0)));
}
