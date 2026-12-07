// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation

/// The two graphs of the soak page.
enum SoakGraph: Sendable, Hashable {
    /// Connect time against the cycle number, with the failed cycles marked under it.
    case overTheRun
    /// How many cycles had a connect time in each band of milliseconds.
    case distribution
}

/// One point of the graph of connect time against the cycle number. It is one
/// cycle while the run has no more cycles than the graph has columns. In a
/// longer run it is several cycles in a row, `connectMs` is the longest of
/// their connect times, and `started` is the start of the first of them.
struct SoakColumn: Sendable, Equatable {
    var firstCycle: Int
    var lastCycle: Int
    var started: Date
    var connectMs: Double?
    var connectionFailures: Int
    var commandFailures: Int
}

/// The connect times of a run counted into bands of `bandWidth` milliseconds.
/// The first band starts at `lowerBound`. `counts` is empty when no cycle of
/// the run has a connect time.
struct SoakHistogram: Sendable, Equatable {
    let lowerBound: Int
    let bandWidth: Int
    let counts: [Int]
}

/// The arithmetic and the text of the two graphs of the soak page. It has no
/// state and draws nothing. `SoakRunChart` and `SoakDistributionChart` draw
/// from what it returns.
enum SoakChart {
    /// The samples as at most `limit` columns, in cycle order. A run of more
    /// cycles than that is divided into `limit` groups of neighbouring cycles.
    /// A column keeps the longest connect time of its group, because a slow
    /// connection is what the graph is read for, and it keeps the count of
    /// each kind of failure.
    static func columns(_ samples: [SoakSample], limit: Int) -> [SoakColumn] {
        precondition(limit >= 1)
        var columns: [SoakColumn] = []
        columns.reserveCapacity(min(samples.count, limit))
        for (index, sample) in samples.enumerated() {
            let connectionFailures = sample.result == .connectionFailed ? 1 : 0
            let commandFailures = sample.result == .commandFailed ? 1 : 0
            if columnOf(index: index, count: samples.count, limit: limit) == columns.count {
                columns.append(
                    SoakColumn(
                        firstCycle: sample.cycle, lastCycle: sample.cycle, started: sample.started,
                        connectMs: sample.connectMs, connectionFailures: connectionFailures,
                        commandFailures: commandFailures))
            } else {
                var column = columns[columns.count - 1]
                column.lastCycle = sample.cycle
                column.connectMs = longer(column.connectMs, sample.connectMs)
                column.connectionFailures += connectionFailures
                column.commandFailures += commandFailures
                columns[columns.count - 1] = column
            }
        }
        return columns
    }

    /// The column that has the sample at `index` of `count` samples.
    static func columnOf(index: Int, count: Int, limit: Int) -> Int {
        count <= limit ? index : index * limit / count
    }

    /// The gridlines of a vertical axis that reaches `largest`: the distance
    /// between them from `step`, and how many of them are above zero, which
    /// is `most` or fewer. The count varies so that the largest value is in
    /// the top third of the axis or higher. An axis has one gridline above
    /// zero when `largest` is 0.
    static func axis(largest: Double, smallest: Int, most: Int = 5) -> (step: Int, divisions: Int) {
        let step = step(largest: largest, smallest: smallest, divisions: most)
        return (step, max(1, Int((largest / Double(step)).rounded(.up))))
    }

    /// The distance between the gridlines of an axis that reaches `largest`
    /// with `divisions` of them above zero or fewer. It is the first value of
    /// `smallest` times 1, 2, 5, 10, 20, 50 and so on that is large enough.
    static func step(largest: Double, smallest: Int, divisions: Int = 4) -> Int {
        var step = smallest
        var doublings = 0
        while Double(step * divisions) < largest {
            // From a value that starts with 2, the next is 5, which is 2.5 times it.
            step = doublings % 3 == 1 ? step * 5 / 2 : step * 2
            doublings += 1
        }
        return step
    }

    /// The connect times in at most `limit` bands. The band width is the
    /// smallest of 10, 20, 50, 100 ms and so on that covers the shortest and
    /// the longest time in that many bands. A time on the boundary of two
    /// bands is counted in the upper one.
    static func histogram(_ samples: [SoakSample], limit: Int = 12) -> SoakHistogram {
        precondition(limit >= 1)
        let times = samples.compactMap(\.connectMs)
        guard let shortest = times.min(), let longest = times.max() else {
            return SoakHistogram(lowerBound: 0, bandWidth: 0, counts: [])
        }
        func band(_ milliseconds: Double, _ width: Int) -> Int { Int(milliseconds / Double(width)) }

        var width = 10
        var doublings = 0
        while band(longest, width) - band(shortest, width) + 1 > limit {
            width = doublings % 3 == 1 ? width * 5 / 2 : width * 2
            doublings += 1
        }
        let first = band(shortest, width)
        var counts = [Int](repeating: 0, count: band(longest, width) - first + 1)
        for time in times {
            counts[band(time, width) - first] += 1
        }
        return SoakHistogram(lowerBound: first * width, bandWidth: width, counts: counts)
    }

    /// The cycle numbers under the graph of connect time, each with the
    /// column it is printed under: cycle 1, and up to five round numbers
    /// after it. Cycle 1 and the first round number are a tenth of the
    /// plot's width apart or more, so the two are not printed over each
    /// other.
    static func cycleLabels(count: Int, limit: Int) -> [(column: Int, cycle: Int)] {
        guard count > 0 else { return [] }
        func column(_ cycle: Int) -> Int { columnOf(index: cycle - 1, count: count, limit: limit) }

        var labels: [(column: Int, cycle: Int)] = []
        let step = step(largest: Double(count), smallest: 1, divisions: 5)
        if step > 1 {
            labels.append((column(1), 1))
        }
        for cycle in stride(from: step, through: count, by: step) {
            labels.append((column(cycle), cycle))
        }
        return labels
    }

    /// The run in one sentence, for example "80 cycles, connect time 601 to
    /// 1,640 ms, 2 connection failures, 1 command failure". It is the
    /// accessibility label of the graph and a line of the shared image.
    static func summary(_ samples: [SoakSample]) -> String {
        let connectionFailures = samples.count { $0.result == .connectionFailed }
        let commandFailures = samples.count { $0.result == .commandFailed }
        let times = samples.compactMap(\.connectMs)
        var range = "no connect time"
        if let shortest = times.min(), let longest = times.max() {
            range = "connect time \(milliseconds(shortest)) to \(milliseconds(longest)) ms"
        }
        return [
            counted(samples.count, "cycle"), range,
            counted(connectionFailures, "connection failure"), counted(commandFailures, "command failure"),
        ].joined(separator: ", ")
    }

    /// The line under the card's title for the graph of connect time. It
    /// says how many cycles a point is when a run of `count` cycles is
    /// drawn in `limit` columns.
    static func runCaption(count: Int, limit: Int) -> String {
        count <= limit
            ? "Milliseconds, for each cycle of the run"
            : "Milliseconds, each point the slowest of up to \((count + limit - 1) / limit) cycles"
    }

    /// The line under the card's title for the histogram.
    static func distributionCaption(_ histogram: SoakHistogram) -> String {
        histogram.counts.isEmpty
            ? "Number of cycles in each band of connect time"
            : "Number of cycles in each \(histogram.bandWidth) ms band"
    }

    /// The line under the histogram that says how many of the run's `count`
    /// cycles it counts. Nil when every cycle has a connect time.
    static func distributionNote(_ histogram: SoakHistogram, count: Int) -> String? {
        let counted = histogram.counts.reduce(0, +)
        return counted == count
            ? nil
            : "\(number(counted)) of \(self.counted(count, "cycle")). A cycle that failed before it connected has no connect time."
    }

    /// The two lines of the box beside a selected column. The first is the
    /// cycle and its start time, or the range of cycles in a long run. The
    /// second is the connect time and the failures.
    static func callout(_ column: SoakColumn, timeZone: TimeZone = .current) -> (title: String, detail: String) {
        let single = column.firstCycle == column.lastCycle
        let title = single
            ? "Cycle \(number(column.firstCycle)) at \(time(column.started, "HH:mm:ss", timeZone))"
            : "Cycles \(number(column.firstCycle)) to \(number(column.lastCycle))"

        var parts: [String] = []
        if let connectMs = column.connectMs {
            parts.append("\(single ? "" : "slowest ")\(milliseconds(connectMs)) ms")
        }
        if single {
            if column.connectionFailures > 0 {
                parts.append("connection failed")
            }
            if column.commandFailures > 0 {
                parts.append("command failed")
            }
        } else if column.connectionFailures + column.commandFailures > 0 {
            parts.append("\(number(column.connectionFailures + column.commandFailures)) failed")
        }
        return (title, parts.joined(separator: ", "))
    }

    /// The top left corner of the box beside a selected column. `x` is the
    /// column's position and `y` is its point's, nil when the column has no
    /// connect time. The box is 8 points to the side of the column that has
    /// more room, and inside `plot`. It is at the top of the plot, or at the
    /// bottom when the point is in the part of the plot that the box covers
    /// at the top, so the box is never drawn over the point.
    static func calloutOrigin(x: Double, y: Double?, size: CGSize, plot: CGRect) -> CGPoint {
        var left = x > plot.midX ? x - 8 - size.width : x + 8
        left = max(plot.minX, min(left, plot.maxX - size.width))
        let covered = y.map { $0 < plot.minY + 2 + size.height + 8 } ?? false
        return CGPoint(x: left, y: covered ? plot.maxY - size.height - 2 : plot.minY + 2)
    }

    /// The column under a tap at `fraction` of the plot's width, from 0 at
    /// its left edge. Nil for a tap outside the plot.
    static func column(atFraction fraction: Double, of count: Int) -> Int? {
        guard count > 0, fraction >= 0, fraction < 1 else { return nil }
        return min(count - 1, Int(fraction * Double(count)))
    }

    /// A whole number with a comma between its thousands, for example
    /// "1,640". The app's text is English in every region, so the number is
    /// not written in the phone's locale.
    static func number(_ value: Int) -> String {
        value.formatted(.number.locale(english))
    }

    /// A time in milliseconds as a whole number.
    static func milliseconds(_ value: Double) -> String {
        number(Int(value.rounded()))
    }

    /// A date in a fixed format, for example "yyyy-MM-dd HH:mm:ss". The
    /// `en_US_POSIX` locale gives the same digits and the 24-hour clock in
    /// every region.
    static func time(_ date: Date, _ format: String, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    private static let english = Locale(identifier: "en_US")

    private static func counted(_ count: Int, _ noun: String) -> String {
        "\(number(count)) \(noun)\(count == 1 ? "" : "s")"
    }

    private static func longer(_ a: Double?, _ b: Double?) -> Double? {
        guard let a else { return b }
        guard let b else { return a }
        return max(a, b)
    }
}
