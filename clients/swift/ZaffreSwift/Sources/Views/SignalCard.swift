// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Charts
import SwiftUI
import UIKit

/// The colours of the signal strength graph and of the markers in the
/// device list.
enum SignalPalette {
    /// The background of `SignalCard`, and of the wider line under a
    /// coloured line.
    static let surface = Color(.secondarySystemGroupedBackground)

    /// The colour of a slot of `RssiColours`, in the light or the dark theme.
    static func colour(slot: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = (traits.userInterfaceStyle == .dark ? RssiColours.dark : RssiColours.light)[slot]
            return UIColor(
                red: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255,
                blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
        })
    }
}

/// The Signal strength card of the device list page: the title and the graph
/// of `AppModel.rssiHistory`. The markers that colour the lines are in the
/// rows of the list, in `DeviceRow`.
struct SignalCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Signal strength")
                .font(.headline)
            SignalChart(history: model.rssiHistory, colours: model.rssiColours)
                .frame(maxWidth: 520)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("rssi-card")
    }
}

/// The signal strength graph: one line for each device of `history` over
/// the last `RssiHistory.window`, on a fixed scale from `weakest` to
/// `strongest`. Every device is drawn. A room can have twenty devices and
/// there are eight colours that can be told apart, so a line is grey until
/// the user colours it from the list. The graph prints no device names. The
/// marker in a device's row of the list has the colour of its line, and a
/// name at the end of a line would move with every reading.
struct SignalChart: View {
    let history: RssiHistory
    let colours: RssiColours

    /// The bottom of the scale, in dBm. A weaker reading is drawn on the baseline.
    static let weakest = -100
    /// The top of the scale, in dBm. A stronger reading is drawn at the top.
    static let strongest = -30

    /// The colour of a line that the user has not coloured: the colour of
    /// secondary text at 55% opacity.
    private static let grey = Color(.secondaryLabel).opacity(0.55)

    @ScaledMetric(relativeTo: .caption2) private var gutter = 30.0

    var body: some View {
        // In order of device id, so that the lines are stacked the same way
        // each time the graph is drawn.
        let lines = history.devices.keys.sorted().map { id in
            Line(id: id, slot: colours.slot(of: id), points: points(history.devices[id] ?? []))
        }
        let grey = lines.filter { $0.slot == nil }
        let coloured = lines.filter { $0.slot != nil }
        let window = RssiHistory.window
        let labels = ["\(Int(window)) s ago", "\(Int(window / 2)) s", "now"]

        Chart {
            ForEach(grey) { line in
                if line.points.count == 1 {
                    // One reading has no line to draw, so it is drawn as a dot.
                    PointMark(x: .value("Seconds", line.points[0].seconds), y: .value("dBm", line.points[0].dbm))
                        .symbol {
                            Circle()
                                .fill(Self.grey)
                                .frame(width: 3, height: 3)
                        }
                } else {
                    ForEach(line.points) { point in
                        LineMark(
                            x: .value("Seconds", point.seconds), y: .value("dBm", point.dbm),
                            series: .value("Device", line.id))
                    }
                    .foregroundStyle(Self.grey)
                    .lineStyle(StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                }
            }

            // A coloured line is drawn after the grey ones, on a wider line
            // of the card's colour that separates it from the lines it crosses.
            ForEach(coloured) { line in
                ForEach(line.points) { point in
                    LineMark(
                        x: .value("Seconds", point.seconds), y: .value("dBm", point.dbm),
                        series: .value("Device", "\(line.id) surface"))
                }
                .foregroundStyle(SignalPalette.surface)
                .lineStyle(StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                ForEach(line.points) { point in
                    LineMark(
                        x: .value("Seconds", point.seconds), y: .value("dBm", point.dbm),
                        series: .value("Device", line.id))
                }
                .foregroundStyle(SignalPalette.colour(slot: line.slot ?? 0))
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }

            // The disc at the end of a coloured line marks its latest
            // reading. The discs are drawn after every line, so no line
            // covers one.
            ForEach(coloured) { line in
                if let last = line.points.last {
                    PointMark(x: .value("Seconds", last.seconds), y: .value("dBm", last.dbm))
                        .symbol {
                            Circle()
                                .fill(SignalPalette.colour(slot: line.slot ?? 0))
                                .stroke(SignalPalette.surface, lineWidth: 2)
                                .frame(width: 10, height: 10)
                        }
                }
            }
        }
        .chartXScale(domain: -window...0)
        .chartYScale(domain: Self.weakest...Self.strongest)
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: Self.weakest, to: Self.strongest, by: 20))) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color(value.index == 0 ? .systemGray2 : .separator))
                AxisValueLabel {
                    Text(String(Self.weakest + value.index * 20))
                        .font(.caption2)
                        .foregroundStyle(Color(.secondaryLabel))
                        .frame(width: gutter, alignment: .trailing)
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: [-window, -window / 2, 0]) { value in
                AxisValueLabel(anchor: [.topLeading, .top, .topTrailing][value.index]) {
                    Text(labels[value.index])
                        .font(.caption2)
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
        }
        .chartLegend(.hidden)
        .chartPlotStyle { plot in
            plot.frame(height: 140)
        }
        // Room for the half of a disc that is outside the plot when a
        // coloured line ends at the top or at the right edge.
        .padding(.top, 6)
        .padding(.trailing, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Signal strength of \(lines.count) \(lines.count == 1 ? "device" : "devices") over the last \(Int(window)) seconds")
    }

    /// One reading of a line: how long before the latest readings it was
    /// taken, as a negative number of seconds, and its strength inside the
    /// scale.
    private struct Point: Identifiable {
        let id: Int
        let seconds: Double
        let dbm: Int
    }

    private struct Line: Identifiable {
        let id: String
        let slot: Int?
        let points: [Point]
    }

    private func points(_ readings: [RssiReading]) -> [Point] {
        readings.enumerated().map { index, reading in
            Point(
                id: index,
                seconds: max(-RssiHistory.window, min(0, reading.at.timeIntervalSince(history.taken))),
                dbm: max(Self.weakest, min(Self.strongest, reading.dbm)))
        }
    }
}

/// The marker at the start of a row of the device list: a ring while the
/// device's line in the signal strength graph is grey, and a disc of the
/// line's colour otherwise. A tap toggles the colour.
struct SignalMarker: View {
    /// The row's title, for the accessibility label.
    let title: String
    /// The device's slot of `RssiColours`, or nil when its line is grey.
    let slot: Int?
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Group {
                if let slot {
                    Circle()
                        .fill(SignalPalette.colour(slot: slot))
                } else {
                    Circle()
                        .strokeBorder(Color.secondary, lineWidth: 1.5)
                }
            }
            .frame(width: 13, height: 13)
            // The tap target is 44 points square around the 13-point marker.
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        // A button of this style acts on a tap inside its own frame only. A
        // tap on it does not select the row, which would open the device.
        .buttonStyle(.borderless)
        .accessibilityLabel("Colour the line of \(title)")
        .accessibilityAddTraits(slot == nil ? [] : .isSelected)
        .accessibilityIdentifier("device-marker")
    }
}
