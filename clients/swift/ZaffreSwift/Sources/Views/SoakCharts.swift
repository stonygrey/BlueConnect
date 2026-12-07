// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Charts
import SwiftUI
import UIKit

/// The colours of a soak graph.
struct SoakPalette {
    let surface: Color
    let ink: Color
    let secondaryInk: Color
    let grid: Color
    let axis: Color
    let strip: Color
    let line: Color
    let connectionFailed: Color
    let commandFailed: Color

    /// The colours of the soak page, which follow the light or the dark
    /// theme. `surface` is the background of a row of the page's list.
    static let page = SoakPalette(
        surface: Color(.secondarySystemGroupedBackground),
        ink: Color(.label),
        secondaryInk: Color(.secondaryLabel),
        grid: Color(.separator),
        axis: Color(.systemGray2),
        strip: Color(.tertiarySystemGroupedBackground),
        line: .accentColor,
        connectionFailed: Color(.systemRed),
        commandFailed: Color(.systemOrange))

    /// The light theme's value of each colour, on white, for a shared image.
    /// The image is opened outside the app, where the app's theme does not
    /// apply. The line is the system blue, which is the app's accent colour
    /// on an iPhone.
    static let file = SoakPalette(
        surface: .white,
        ink: light(.label),
        secondaryInk: light(.secondaryLabel),
        grid: light(.separator),
        axis: light(.systemGray2),
        strip: light(.tertiarySystemGroupedBackground),
        line: light(.systemBlue),
        connectionFailed: light(.systemRed),
        commandFailed: light(.systemOrange))

    private static func light(_ colour: UIColor) -> Color {
        Color(uiColor: colour.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)))
    }
}

/// The marker of a cycle whose connection failed: a disc with a cross, 12
/// points across. `outline` is the colour behind the marker. The markers of
/// neighbouring columns overlap in a run of more than about 22 cycles, and
/// the outline separates each from the one under it.
struct ConnectionFailedMarker: View {
    let palette: SoakPalette
    let outline: Color

    var body: some View {
        ZStack {
            Circle()
                .fill(palette.connectionFailed)
            Circle()
                .stroke(outline, lineWidth: 1.5)
            Path { path in
                path.move(to: CGPoint(x: 3.6, y: 3.6))
                path.addLine(to: CGPoint(x: 8.4, y: 8.4))
                path.move(to: CGPoint(x: 8.4, y: 3.6))
                path.addLine(to: CGPoint(x: 3.6, y: 8.4))
            }
            .stroke(palette.surface, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        .frame(width: 12, height: 12)
    }
}

/// The marker of a cycle whose command failed: a triangle. The two markers
/// differ in shape, so they can be told apart without their colours.
struct CommandFailedMarker: View {
    let palette: SoakPalette
    let outline: Color

    var body: some View {
        let triangle = Path { path in
            path.move(to: CGPoint(x: 6.4, y: 0.2))
            path.addLine(to: CGPoint(x: 12.8, y: 11.6))
            path.addLine(to: CGPoint(x: 0, y: 11.6))
            path.closeSubpath()
        }
        ZStack {
            triangle.fill(palette.commandFailed)
            triangle.stroke(outline, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .frame(width: 12.8, height: 12)
    }
}

/// The height of the plot of both soak graphs, in points.
private let plotHeight = 140.0

/// The graph of connect time against the cycle number. A run of more than
/// `limit` cycles is drawn as `limit` points, each the slowest of its
/// cycles. Under the plot is a strip with a marker for each failed cycle,
/// then the cycle numbers, then a legend of the two markers.
///
/// The strip is part of the chart, so that a marker is at the horizontal
/// position of its cycle's point. The chart's vertical scale goes below zero
/// by the height of the strip, and the strip and its markers are drawn at
/// values in that range. The gridlines and their labels stop at zero.
struct SoakRunChart: View {
    let samples: [SoakSample]
    let limit: Int
    let palette: SoakPalette
    /// The column that is marked with a hairline, a disc, and a box of text.
    var selected: Int?
    /// Called with the column under a tap. Nil for a graph that is not tapped.
    var select: ((Int) -> Void)?

    /// The width of the labels of the vertical axis. It is wide enough for
    /// "100,000", and it grows with the text size.
    @ScaledMetric(relativeTo: .caption2) private var gutter = 44.0

    // The strip, in points under the baseline of the plot.
    private static let stripGap = 5.0
    private static let stripHeight = 20.0

    var body: some View {
        let columns = SoakChart.columns(samples, limit: limit)
        let axis = SoakChart.axis(largest: columns.compactMap(\.connectMs).max() ?? 0, smallest: 10)
        let top = Double(axis.step * axis.divisions)
        // The value of one point of height, which places the strip.
        let unit = top / plotHeight
        let stripTop = -Self.stripGap * unit
        let stripBottom = -(Self.stripGap + Self.stripHeight) * unit
        let stripMiddle = (stripTop + stripBottom) / 2
        let marked = selected.flatMap { columns.indices.contains($0) ? $0 : nil }
        let labels = SoakChart.cycleLabels(count: samples.count, limit: limit)

        VStack(alignment: .leading, spacing: 6) {
            Chart {
                RectangleMark(
                    xStart: .value("Column", -0.5), xEnd: .value("Column", Double(columns.count) - 0.5),
                    yStart: .value("Milliseconds", stripBottom), yEnd: .value("Milliseconds", stripTop)
                )
                .foregroundStyle(palette.strip)
                .cornerRadius(4)

                if let marked {
                    RuleMark(
                        x: .value("Column", Double(marked)),
                        yStart: .value("Milliseconds", 0), yEnd: .value("Milliseconds", top)
                    )
                    .foregroundStyle(palette.secondaryInk)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                }

                // One line for each unbroken run of columns that have a
                // connect time. A run of one column is drawn as a dot.
                ForEach(Self.runs(columns)) { run in
                    if run.points.count == 1 {
                        PointMark(x: .value("Column", Double(run.id)), y: .value("Milliseconds", run.points[0].ms))
                            .symbol {
                                Circle()
                                    .fill(palette.line)
                                    .frame(width: 4, height: 4)
                            }
                    } else {
                        ForEach(run.points) { point in
                            LineMark(
                                x: .value("Column", Double(point.id)), y: .value("Milliseconds", point.ms),
                                series: .value("Run", run.id)
                            )
                        }
                        .foregroundStyle(palette.line)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                }

                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    if column.connectionFailures > 0 {
                        PointMark(x: .value("Column", Double(index)), y: .value("Milliseconds", stripMiddle))
                            .symbol { ConnectionFailedMarker(palette: palette, outline: palette.strip) }
                    }
                    if column.commandFailures > 0 {
                        PointMark(x: .value("Column", Double(index)), y: .value("Milliseconds", stripMiddle))
                            .symbol { CommandFailedMarker(palette: palette, outline: palette.strip) }
                    }
                }

                if let marked, let ms = columns[marked].connectMs {
                    PointMark(x: .value("Column", Double(marked)), y: .value("Milliseconds", ms))
                        .symbol {
                            Circle()
                                .fill(palette.line)
                                .stroke(palette.surface, lineWidth: 2)
                                .frame(width: 10, height: 10)
                        }
                }
            }
            // A column's point is at the middle of its share of the plot's width.
            .chartXScale(domain: -0.5...(Double(max(columns.count, 1)) - 0.5))
            .chartYScale(domain: stripBottom...top)
            .chartYAxis {
                AxisMarks(position: .leading, values: (0...axis.divisions).map { Double($0 * axis.step) }) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                        .foregroundStyle(value.index == 0 ? palette.axis : palette.grid)
                    AxisValueLabel {
                        axisLabel(SoakChart.number(value.index * axis.step))
                    }
                }
                AxisMarks(position: .leading, values: [stripMiddle]) { _ in
                    AxisValueLabel {
                        axisLabel("Failed")
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: labels.map { Double($0.column) }) { value in
                    // A number is centred under its column. The chart clips
                    // or leaves out a label that crosses its edge, so a
                    // number near the left edge starts under its column and
                    // a number near the right edge ends under its column.
                    // With the `.top` anchor the chart puts the leading edge
                    // of a label under its column, so a centred number is
                    // given a frame 1 point wide, and its text is drawn
                    // centred on that frame and wider than it.
                    let middle = (Double(labels[value.index].column) + 0.5) / Double(columns.count)
                    let centred = middle >= 0.03 && middle <= 0.92
                    AxisValueLabel(
                        anchor: middle < 0.03 ? .topLeading : middle > 0.92 ? .topTrailing : .top, horizontalSpacing: 0
                    ) {
                        Text(SoakChart.number(labels[value.index].cycle))
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryInk)
                            .fixedSize()
                            .frame(width: centred ? 1 : nil)
                    }
                }
            }
            .chartLegend(.hidden)
            .chartPlotStyle { plot in
                plot.frame(height: plotHeight + Self.stripGap + Self.stripHeight)
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let frame = proxy.plotFrame {
                        let plot = geometry[frame]
                        if let select {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture { location in
                                    let fraction = (location.x - plot.minX) / plot.width
                                    if let column = SoakChart.column(atFraction: fraction, of: columns.count) {
                                        select(column)
                                    }
                                }
                        }
                        if let marked, let x = proxy.position(forX: Double(marked)) {
                            // The part of the plot above the baseline. The
                            // box is not drawn over the strip.
                            let times = CGRect(x: plot.minX, y: plot.minY, width: plot.width, height: plotHeight)
                            let y = columns[marked].connectMs.flatMap { proxy.position(forY: $0) }
                            CalloutPlacement(x: plot.minX + x, y: y.map { plot.minY + $0 }, plot: times) {
                                callout(columns[marked])
                            }
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                axisLabel("Cycle")
            }

            HStack(spacing: 6) {
                ConnectionFailedMarker(palette: palette, outline: palette.surface)
                Text("Connection failed")
                    .padding(.trailing, 10)
                CommandFailedMarker(palette: palette, outline: palette.surface)
                Text("Command failed")
            }
            .font(.caption2)
            .foregroundStyle(palette.secondaryInk)
            .padding(.leading, gutter + 8)
        }
    }

    private func axisLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(palette.secondaryInk)
            .frame(width: gutter, alignment: .trailing)
            // With the chart's own spacing, the labels end about 9 points
            // left of the plot. A marker in the first column of the strip
            // is drawn up to 5 points left of the plot.
            .padding(.trailing, 4)
    }

    private func callout(_ column: SoakColumn) -> some View {
        let text = SoakChart.callout(column)
        return VStack(alignment: .leading, spacing: 2) {
            Text(text.title)
                .foregroundStyle(palette.secondaryInk)
            Text(text.detail)
                .fontWeight(.medium)
                .foregroundStyle(palette.ink)
        }
        .font(.caption2)
        .monospacedDigit()
        // `SoakChart.calloutOrigin` places the box clear of the point while
        // the box is under half the height of the plot, so its text stops
        // growing at this size.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(palette.axis, lineWidth: 1)
        }
    }

    /// One point of the line: its column and its connect time.
    private struct Point: Identifiable {
        let id: Int
        let ms: Double
    }

    /// Neighbouring columns that all have a connect time. `id` is the first
    /// of the columns.
    private struct Run: Identifiable {
        let id: Int
        var points: [Point]
    }

    private static func runs(_ columns: [SoakColumn]) -> [Run] {
        var runs: [Run] = []
        var open = false
        for (index, column) in columns.enumerated() {
            guard let ms = column.connectMs else {
                open = false
                continue
            }
            if open {
                runs[runs.count - 1].points.append(Point(id: index, ms: ms))
            } else {
                runs.append(Run(id: index, points: [Point(id: index, ms: ms)]))
                open = true
            }
        }
        return runs
    }
}

/// Places its one subview, the box of a selected column, at
/// `SoakChart.calloutOrigin` for the size the subview asks for. The layout
/// itself has the size it is offered, which is the size of the chart.
private struct CalloutPlacement: Layout {
    let x: Double
    let y: Double?
    let plot: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let box = subviews.first else { return }
        let size = box.sizeThatFits(.unspecified)
        let origin = SoakChart.calloutOrigin(x: x, y: y, size: size, plot: plot)
        box.place(
            at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), anchor: .topLeading,
            proposal: ProposedViewSize(size))
    }
}

/// The histogram of connect times: one bar for each band of `histogram`,
/// with the band edges in milliseconds under the baseline. The count is
/// printed on the tallest bar only, because the axis gives the others.
struct SoakDistributionChart: View {
    let histogram: SoakHistogram
    let palette: SoakPalette

    @ScaledMetric(relativeTo: .caption2) private var gutter = 44.0

    /// The height between the tallest bar and the top gridline, or more. The
    /// count of that bar is printed in it, so the axis is chosen for a value
    /// that is this much taller than the bar.
    @ScaledMetric(relativeTo: .caption2) private var countRoom = 18.0

    /// The width of the narrowest plot the page has, on a phone 375 points
    /// wide. The width of a bar is worked out from it, so that the bars of
    /// twelve bands have a gap between them on every phone.
    private static let narrowestPlot = 250.0

    var body: some View {
        let bands = histogram.counts.count
        let tallest = histogram.counts.max() ?? 0
        let labelled = histogram.counts.firstIndex(of: tallest)
        let room = min(countRoom, plotHeight / 2)
        let axis = SoakChart.axis(largest: Double(tallest) * plotHeight / (plotHeight - room), smallest: 1)
        let top = Double(axis.step * axis.divisions)
        let lower = Double(histogram.lowerBound)
        let width = Double(histogram.bandWidth)
        let bar = bands == 0 ? 0 : min(24, max(2, Self.narrowestPlot / Double(bands) - 4))
        let every = (bands + 3) / 4
        let edges = bands == 0 ? [] : Array(stride(from: 0, through: bands, by: every))

        Chart {
            ForEach(Array(histogram.counts.enumerated()), id: \.offset) { index, count in
                if count > 0 {
                    // A bar of one cycle on a tall axis would be under a
                    // point high, so a bar is 2 points or more.
                    let height = max(Double(count), 2 * top / plotHeight)
                    let mark = BarMark(
                        x: .value("Milliseconds", lower + (Double(index) + 0.5) * width),
                        y: .value("Cycles", height), width: .fixed(bar)
                    )
                    .foregroundStyle(palette.line)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    if index == labelled {
                        mark.annotation(position: .top, spacing: 3) {
                            // A gridline between the bar and the top of
                            // the plot can cross the count. The background
                            // covers that part of the line.
                            Text(SoakChart.number(count))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.ink)
                                .padding(.horizontal, 2)
                                .background(palette.surface)
                        }
                    } else {
                        mark
                    }
                }
            }
        }
        .chartXScale(domain: lower...(lower + Double(max(bands, 1)) * max(width, 1)))
        .chartYScale(domain: 0...top)
        .chartYAxis {
            AxisMarks(position: .leading, values: (0...axis.divisions).map { Double($0 * axis.step) }) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(value.index == 0 ? palette.axis : palette.grid)
                AxisValueLabel {
                    axisLabel(SoakChart.number(value.index * axis.step))
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: edges.map { lower + Double($0) * width }) { value in
                // A value is centred under its band edge. The chart does not
                // draw a label that crosses the edge of the plot, so the
                // value of the first edge starts at it and the value of the
                // last edge ends at it. With the `.top` anchor the chart
                // puts the leading edge of a label at its band edge, so a
                // centred value is given a frame 1 point wide, and its text
                // is drawn centred on that frame and wider than it.
                let edge = edges[value.index]
                let centred = edge != 0 && edge != bands
                AxisValueLabel(
                    anchor: edge == 0 ? .topLeading : edge == bands ? .topTrailing : .top, horizontalSpacing: 0
                ) {
                    Text(SoakChart.number(histogram.lowerBound + edge * histogram.bandWidth))
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryInk)
                        .fixedSize()
                        .frame(width: centred ? 1 : nil)
                }
            }
        }
        .chartLegend(.hidden)
        .chartPlotStyle { plot in
            plot.frame(height: plotHeight)
        }
        .overlay(alignment: .bottomLeading) {
            if bands > 0 {
                axisLabel("ms")
            }
        }
    }

    private func axisLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(palette.secondaryInk)
            .frame(width: gutter, alignment: .trailing)
            // With the chart's own spacing, the labels end about 9 points
            // left of the plot. A marker in the first column of the strip
            // is drawn up to 5 points left of the plot.
            .padding(.trailing, 4)
    }
}
