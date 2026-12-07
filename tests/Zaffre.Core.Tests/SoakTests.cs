// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;
using System.Xml.Linq;

using Zaffre.Services.Abstractions;
using Zaffre.Soak;

namespace Zaffre.Core.Tests;

/// <summary>
/// <see cref="SoakChart"/>, <see cref="SoakCsv"/>, and <see cref="SoakSvg"/>,
/// on runs built by <see cref="Run"/>. Cycle 1 of every run starts at
/// 21:02:41 local time on 2026-12-01, and each later cycle 4 seconds after
/// the one before it.
/// </summary>
public sealed class SoakTests
{
    private static readonly DateTime Start = new(2026, 12, 1, 21, 2, 41, DateTimeKind.Local);

    /// <summary>A sample for each argument: a connect time in milliseconds, or null for a cycle whose connection failed.</summary>
    private static List<SoakSample> Run(params double?[] milliseconds)
        => [.. milliseconds.Select((time, index) => new SoakSample(
            index + 1,
            Start.AddSeconds(4 * index),
            time is { } value ? TimeSpan.FromMilliseconds(value) : null,
            time is null ? SoakResult.ConnectionFailed : SoakResult.Passed))];

    [Fact]
    public void A_short_run_has_one_column_for_each_cycle()
    {
        var columns = SoakChart.Columns(Run(700, null, 820), limit: 10);

        Assert.Equal(3, columns.Count);
        Assert.Equal(new SoakColumn(1, 1, Start, TimeSpan.FromMilliseconds(700), 0, 0), columns[0]);
        Assert.Equal(new SoakColumn(2, 2, Start.AddSeconds(4), null, 1, 0), columns[1]);
        Assert.Equal(3, columns[2].FirstCycle);
    }

    [Fact]
    public void A_long_run_is_merged_and_a_column_keeps_its_slowest_cycle_and_its_failures()
    {
        var samples = Run(700, 900, null, 650, 610, 1640);
        samples[4] = samples[4] with { Result = SoakResult.CommandFailed };

        var columns = SoakChart.Columns(samples, limit: 3);

        Assert.Equal(3, columns.Count);
        Assert.Equal(new SoakColumn(1, 2, Start, TimeSpan.FromMilliseconds(900), 0, 0), columns[0]);
        Assert.Equal(new SoakColumn(3, 4, Start.AddSeconds(8), TimeSpan.FromMilliseconds(650), 1, 0), columns[1]);
        Assert.Equal(new SoakColumn(5, 6, Start.AddSeconds(16), TimeSpan.FromMilliseconds(1640), 0, 1), columns[2]);
    }

    [Fact]
    public void A_column_of_cycles_that_all_failed_to_connect_has_no_connect_time()
    {
        var columns = SoakChart.Columns(Run(null, null, 700, 710), limit: 2);

        Assert.Null(columns[0].ConnectTime);
        Assert.Equal(2, columns[0].ConnectionFailures);
    }

    [Theory]
    [InlineData(0, 50)]
    [InlineData(200, 50)]
    [InlineData(201, 100)]
    [InlineData(756, 250)]
    [InlineData(1640, 500)]
    [InlineData(2001, 1000)]
    [InlineData(30000, 10000)]
    public void The_step_is_the_first_of_50_100_250_500_that_reaches_the_largest_value_in_four_steps(double longest, int step)
        => Assert.Equal(step, SoakChart.Step(longest, smallest: 50));

    [Theory]
    [InlineData(0, 10, 1)]
    [InlineData(80, 20, 4)]
    [InlineData(3561, 1000, 4)]
    [InlineData(4141, 1000, 5)]
    [InlineData(5001, 2000, 3)]
    [InlineData(30000, 10000, 3)]
    public void The_time_axis_has_five_gridlines_or_fewer_and_the_longest_time_in_its_top_third(double longest, int step, int divisions)
        => Assert.Equal((step, divisions), SoakChart.Axis(longest, smallest: 10));

    [Theory]
    [InlineData(0, 1, 1)]
    [InlineData(1, 1, 2)]
    [InlineData(4, 1, 5)]
    [InlineData(9, 5, 3)]
    [InlineData(95, 50, 3)]
    [InlineData(143, 50, 4)]
    [InlineData(150, 50, 4)]
    [InlineData(1200, 500, 3)]
    public void The_count_axis_has_five_gridlines_or_fewer_and_its_top_is_18_of_140_units_or_more_above_the_tallest_bar(int tallest, int step, int divisions)
    {
        Assert.Equal((step, divisions), SoakChart.CountAxis(tallest, plotHeight: 140, countRoom: 18));
        Assert.True(tallest * 140.0 / (step * divisions) <= 140 - 18);
    }

    [Theory]
    [InlineData(4, 1)]
    [InlineData(5, 2)]
    [InlineData(37, 10)]
    [InlineData(41, 20)]
    public void The_count_step_is_the_first_of_1_2_5_10_that_reaches_the_tallest_bar_in_four_steps(int tallest, int step)
        => Assert.Equal(step, SoakChart.Step(tallest, smallest: 1));

    [Fact]
    public void The_histogram_counts_each_connect_time_into_its_band()
    {
        var histogram = SoakChart.Histogram(Run(601, 650, 699.9, 700, 812, null, 1640));

        Assert.Equal(600, histogram.LowerBound);
        Assert.Equal(100, histogram.BandWidth);
        Assert.Equal("3,1,1,0,0,0,0,0,0,0,1", string.Join(",", histogram.Counts));
    }

    [Fact]
    public void The_histogram_has_narrow_bands_for_times_that_are_close_together()
    {
        var histogram = SoakChart.Histogram(Run(601, 615, 688));

        Assert.Equal(600, histogram.LowerBound);
        Assert.Equal(10, histogram.BandWidth);
        Assert.Equal(9, histogram.Counts.Length);
    }

    [Fact]
    public void The_histogram_of_a_run_with_no_connect_time_is_empty()
        => Assert.Empty(SoakChart.Histogram(Run(null, null)).Counts);

    [Fact]
    public void The_csv_has_a_line_for_each_cycle_and_an_empty_connect_time_for_a_failed_connection()
    {
        var samples = Run(700.04, null, 812.46);
        samples[2] = samples[2] with { Result = SoakResult.CommandFailed };
        var offset = TimeZoneInfo.Local.GetUtcOffset(Start);
        var zone = $"{(offset < TimeSpan.Zero ? '-' : '+')}{offset:hh\\:mm}";

        var lines = SoakCsv.Write(samples).Split('\n');

        Assert.Equal(
            [
                "cycle,started,connect_ms,result",
                $"1,2026-12-01T21:02:41.000{zone},700.0,passed",
                $"2,2026-12-01T21:02:45.000{zone},,connection_failed",
                $"3,2026-12-01T21:02:49.000{zone},812.5,command_failed",
                "",
            ],
            lines);
    }

    [Fact]
    public void The_page_graph_is_well_formed_and_its_line_has_a_gap_at_a_failed_connection()
    {
        var image = SoakSvg.Page(Run(500, 1000, null, 2000), SoakView.OverTheRun);

        var svg = XDocument.Parse(image.Svg).Root!;
        XNamespace ns = "http://www.w3.org/2000/svg";
        var line = svg.Elements(ns + "path").First(path => path.Attribute("style")!.Value.Contains("stroke-width:2"));

        // Four columns on a plot 272 wide from 52: centres at 86, 154, 222
        // and 290. The axis reaches 2,000 ms over 140 units from 156 up.
        // The last cycle has no neighbour with a connect time, so its
        // sub-path is a line of no length.
        Assert.Equal("M86 121L154 86M290 16L290 16", line.Attribute("d")!.Value);
        Assert.Equal(4, image.Columns);
        Assert.Equal("Milliseconds, for each cycle of the run", image.Caption);
        Assert.Equal("4 cycles, connect time 500 to 2,000 ms, 1 connection failure, 0 command failures", svg.Attribute("aria-label")!.Value);
        Assert.Contains("var(--mud-palette-primary)", image.Svg);
    }

    [Fact]
    public void The_page_graph_reports_where_its_plot_is_in_percent_of_the_image()
    {
        var image = SoakSvg.Page(Run(500), SoakView.OverTheRun);

        Assert.Equal(52 / 344.0 * 100, image.PlotLeft, 6);
        Assert.Equal(272 / 344.0 * 100, image.PlotWidth, 6);
        Assert.Equal(16 / 226.0 * 100, image.PlotTop, 6);
        Assert.Equal(140 / 226.0 * 100, image.PlotHeight, 6);
    }

    [Fact]
    public void The_selected_cycle_is_described_beside_it()
    {
        var samples = Run(500, null, 812);
        samples[2] = samples[2] with { Result = SoakResult.CommandFailed };

        Assert.Contains(">Cycle 1 at 21:02:41<", SoakSvg.Page(samples, SoakView.OverTheRun, selected: 0).Svg);
        Assert.Contains(">500 ms<", SoakSvg.Page(samples, SoakView.OverTheRun, selected: 0).Svg);
        Assert.Contains(">connection failed<", SoakSvg.Page(samples, SoakView.OverTheRun, selected: 1).Svg);
        Assert.Contains(">812 ms, command failed<", SoakSvg.Page(samples, SoakView.OverTheRun, selected: 2).Svg);
        Assert.DoesNotContain(">Cycle 1 at", SoakSvg.Page(samples, SoakView.OverTheRun, selected: 3).Svg);
    }

    [Fact]
    public void A_merged_graph_says_so_in_its_caption_and_describes_a_column_as_a_range_of_cycles()
    {
        var samples = Run([.. Enumerable.Range(0, 300).Select(index => (double?)(600 + index))]);
        samples[299] = samples[299] with { Result = SoakResult.CommandFailed };

        var image = SoakSvg.Page(samples, SoakView.OverTheRun, selected: SoakSvg.PageColumns - 1);

        Assert.Equal(SoakSvg.PageColumns, image.Columns);
        Assert.Equal("Milliseconds, each point the slowest of up to 3 cycles", image.Caption);
        Assert.Contains(">Cycles 299 to 300<", image.Svg);
        Assert.Contains(">slowest 899 ms, 1 failed<", image.Svg);
    }

    [Fact]
    public void The_distribution_graph_names_its_band_and_the_cycles_it_leaves_out()
    {
        var image = SoakSvg.Page(Run(601, 650, 700, null), SoakView.Distribution);

        XDocument.Parse(image.Svg);
        Assert.Equal(0, image.Columns);
        Assert.Equal("Number of cycles in each 10 ms band", image.Caption);
        Assert.Equal("3 of 4 cycles. A cycle that failed before it connected has no connect time.", image.Note);
    }

    [Fact]
    public void The_count_of_the_tallest_bar_is_under_the_top_gridline_on_a_rectangle_in_the_surface_colour()
    {
        // Three cycles in the first of two bands. The axis reaches 4 over
        // 140 units from 156 up, so the bar's top is at 51. The rectangle is
        // 14 high from 1 above the bar, and the text's baseline is 4 above it.
        var svg = XDocument.Parse(SoakSvg.Page(Run(601, 602, 603, 611), SoakView.Distribution).Svg).Root!;
        XNamespace ns = "http://www.w3.org/2000/svg";
        var count = svg.Elements(ns + "text").Single(text => text.Attribute("font-weight")!.Value == "500");
        var behind = svg.Elements(ns + "rect").Single();

        Assert.Equal("3", count.Value);
        Assert.Equal("47", count.Attribute("y")!.Value);
        Assert.Equal("36", behind.Attribute("y")!.Value);
        Assert.Equal("14", behind.Attribute("height")!.Value);
        Assert.Equal("fill:var(--mud-palette-surface)", behind.Attribute("style")!.Value);
        Assert.True(count.ElementsBeforeSelf(ns + "rect").Any());
    }

    [Fact]
    public void A_count_wider_than_the_first_bar_starts_at_the_left_edge_of_the_plot()
    {
        // 1,200 cycles in the first of twelve bands, whose bar is 18.7 wide
        // from 54. The plot starts at 52.
        var samples = Run([.. Enumerable.Repeat((double?)1005, 1200), 1115]);
        var svg = XDocument.Parse(SoakSvg.Page(samples, SoakView.Distribution).Svg).Root!;
        XNamespace ns = "http://www.w3.org/2000/svg";

        Assert.Equal("52", svg.Elements(ns + "rect").Single().Attribute("x")!.Value);
    }

    [Fact]
    public void The_callout_is_at_the_bottom_of_the_plot_when_the_selected_point_is_under_it_at_the_top()
    {
        // The axis of this run reaches 800 ms. The plot is 140 high from 16
        // and the box is 38 high, 2 inside the plot's edge.
        var samples = Run(100, 800);
        XNamespace ns = "http://www.w3.org/2000/svg";
        string BoxTop(int selected) => XDocument.Parse(SoakSvg.Page(samples, SoakView.OverTheRun, selected).Svg).Root!
            .Elements(ns + "rect").Last().Attribute("y")!.Value;

        Assert.Equal("18", BoxTop(0));
        Assert.Equal("116", BoxTop(1));
    }

    [Fact]
    public void The_graph_of_a_run_with_no_cycle_is_well_formed()
    {
        XDocument.Parse(SoakSvg.Page([], SoakView.OverTheRun).Svg);
        XDocument.Parse(SoakSvg.Page([], SoakView.Distribution).Svg);
    }

    [Fact]
    public void The_shared_image_is_a_document_with_fixed_colours_and_the_run_in_its_header()
    {
        var state = new ConnectionTestState(DeviceName: $"{ProductConstants.DeviceName}", StartTime: Start) { Samples = [.. Run(500, null, 812)] };

        var file = SoakSvg.File($"{ProductConstants.DeviceName} <7030>", state, SoakView.OverTheRun);

        var svg = XDocument.Parse(file).Root!;
        XNamespace ns = "http://www.w3.org/2000/svg";
        var header = svg.Elements(ns + "text").Select(text => text.Value).ToList();
        Assert.Equal(
            [
                "Soak test: connect time",
                $"{ProductConstants.DeviceName} <7030>, started 2026-12-01 21:02:41",
                "3 cycles, connect time 500 to 812 ms, 1 connection failure, 0 command failures",
                "Milliseconds, for each cycle of the run",
            ],
            header);
        Assert.StartsWith("<?xml", file);
        Assert.DoesNotContain("var(", file);
        Assert.Equal("712", svg.Attribute("width")!.Value);
    }

    [Fact]
    public void A_state_made_without_samples_has_an_empty_list()
    {
        Assert.Empty(new ConnectionTestState().Samples);
        Assert.Empty(default(ConnectionTestState).Samples);
    }
}
