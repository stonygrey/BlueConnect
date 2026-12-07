// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import CoreGraphics
import XCTest

@testable import ZaffreSwift

/// `SoakChart` and `SoakCsv`, on runs built by `run`. Cycle 1 of every run
/// starts at 21:02:41 on 2026-12-01 in a zone 8 hours behind UTC, and each
/// later cycle 4 seconds after the one before it.
final class SoakChartTests: XCTestCase {
    private static let zone = TimeZone(secondsFromGMT: -8 * 3600)!

    private static let start: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 21, minute: 2, second: 41))!
    }()

    private func started(_ cycle: Int) -> Date {
        Self.start.addingTimeInterval(Double(4 * (cycle - 1)))
    }

    /// A sample for each argument: a connect time in milliseconds, or nil
    /// for a cycle whose connection failed. The cycles in `commandFailed`
    /// have that result.
    private func run(_ milliseconds: [Double?], commandFailed: Set<Int> = []) -> [SoakSample] {
        milliseconds.enumerated().map { index, time in
            SoakSample(
                cycle: index + 1, started: started(index + 1), connectTime: time.map { .milliseconds($0) },
                result: commandFailed.contains(index + 1) ? .commandFailed : time == nil ? .connectionFailed : .passed)
        }
    }

    func testAShortRunHasOneColumnForEachCycle() {
        let columns = SoakChart.columns(run([700, nil, 820]), limit: 10)

        XCTAssertEqual(columns.count, 3)
        XCTAssertEqual(
            columns[0],
            SoakColumn(firstCycle: 1, lastCycle: 1, started: started(1), connectMs: 700, connectionFailures: 0, commandFailures: 0))
        XCTAssertEqual(
            columns[1],
            SoakColumn(firstCycle: 2, lastCycle: 2, started: started(2), connectMs: nil, connectionFailures: 1, commandFailures: 0))
        XCTAssertEqual(columns[2].firstCycle, 3)
    }

    func testALongRunIsMergedAndAColumnKeepsItsSlowestCycleAndItsFailures() {
        let columns = SoakChart.columns(run([700, 900, nil, 650, 610, 1640], commandFailed: [5]), limit: 3)

        XCTAssertEqual(
            columns,
            [
                SoakColumn(firstCycle: 1, lastCycle: 2, started: started(1), connectMs: 900, connectionFailures: 0, commandFailures: 0),
                SoakColumn(firstCycle: 3, lastCycle: 4, started: started(3), connectMs: 650, connectionFailures: 1, commandFailures: 0),
                SoakColumn(firstCycle: 5, lastCycle: 6, started: started(5), connectMs: 1640, connectionFailures: 0, commandFailures: 1),
            ])
    }

    func testAColumnOfCyclesThatAllFailedToConnectHasNoConnectTime() {
        let columns = SoakChart.columns(run([nil, nil, 700, 710]), limit: 2)

        XCTAssertNil(columns[0].connectMs)
        XCTAssertEqual(columns[0].connectionFailures, 2)
    }

    func testTheColumnOfASampleIsItsIndexTimesTheLimitOverTheCount() {
        XCTAssertEqual(SoakChart.columnOf(index: 7, count: 10, limit: 10), 7)
        XCTAssertEqual(SoakChart.columnOf(index: 0, count: 300, limit: 120), 0)
        XCTAssertEqual(SoakChart.columnOf(index: 149, count: 300, limit: 120), 59)
        XCTAssertEqual(SoakChart.columnOf(index: 299, count: 300, limit: 120), 119)
    }

    func testTheStepIsTheFirstOf50And100And250And500ThatReachesTheLargestValueInFourSteps() {
        for (longest, step) in [(0.0, 50), (200, 50), (201, 100), (756, 250), (1640, 500), (2001, 1000), (30000, 10000)] {
            XCTAssertEqual(SoakChart.step(largest: longest, smallest: 50), step, "\(longest)")
        }
    }

    func testTheTimeAxisHasFiveGridlinesOrFewerAndTheLongestTimeInItsTopThird() {
        for (longest, step, divisions) in [
            (0.0, 10, 1), (80, 20, 4), (3561, 1000, 4), (4141, 1000, 5), (5001, 2000, 3), (30000, 10000, 3),
        ] {
            let axis = SoakChart.axis(largest: longest, smallest: 10)
            XCTAssertEqual(axis.step, step, "\(longest)")
            XCTAssertEqual(axis.divisions, divisions, "\(longest)")
        }
    }

    func testTheCountAxisHasFiveGridlinesOrFewer() {
        for (tallest, step, divisions) in [(4.0, 1, 4), (9, 2, 5), (41, 10, 5), (51, 20, 3)] {
            let axis = SoakChart.axis(largest: tallest, smallest: 1)
            XCTAssertEqual(axis.step, step, "\(tallest)")
            XCTAssertEqual(axis.divisions, divisions, "\(tallest)")
        }
    }

    func testTheCountStepIsTheFirstOf1And2And5And10ThatReachesTheTallestBarInFourSteps() {
        for (tallest, step) in [(4.0, 1), (5, 2), (37, 10), (41, 20)] {
            XCTAssertEqual(SoakChart.step(largest: tallest, smallest: 1), step, "\(tallest)")
        }
    }

    func testTheHistogramCountsEachConnectTimeIntoItsBand() {
        let histogram = SoakChart.histogram(run([601, 650, 699.9, 700, 812, nil, 1640]))

        XCTAssertEqual(histogram.lowerBound, 600)
        XCTAssertEqual(histogram.bandWidth, 100)
        XCTAssertEqual(histogram.counts, [3, 1, 1, 0, 0, 0, 0, 0, 0, 0, 1])
    }

    func testTheHistogramHasNarrowBandsForTimesThatAreCloseTogether() {
        let histogram = SoakChart.histogram(run([601, 615, 688]))

        XCTAssertEqual(histogram.lowerBound, 600)
        XCTAssertEqual(histogram.bandWidth, 10)
        XCTAssertEqual(histogram.counts.count, 9)
    }

    func testTheHistogramOfARunWithNoConnectTimeIsEmpty() {
        XCTAssertTrue(SoakChart.histogram(run([nil, nil])).counts.isEmpty)
    }

    func testTheCsvHasALineForEachCycleAndAnEmptyConnectTimeForAFailedConnection() {
        let lines = SoakCsv.write(run([700.04, nil, 812.46], commandFailed: [3]), timeZone: Self.zone)
            .split(separator: "\n", omittingEmptySubsequences: false)

        XCTAssertEqual(
            lines,
            [
                "cycle,started,connect_ms,result",
                "1,2026-12-01T21:02:41.000-08:00,700.0,passed",
                "2,2026-12-01T21:02:45.000-08:00,,connection_failed",
                "3,2026-12-01T21:02:49.000-08:00,812.5,command_failed",
                "",
            ])
    }

    func testTheCsvHasTheMillisecondsOfTheStartTimeAndAPlusSignForAZoneAtOrAheadOfUtc() {
        let sample = SoakSample(
            cycle: 47, started: Self.start.addingTimeInterval(207.5), connectTime: .milliseconds(1640.2), result: .passed)

        XCTAssertEqual(
            SoakCsv.write([sample], timeZone: Self.zone),
            "cycle,started,connect_ms,result\n47,2026-12-01T21:06:08.500-08:00,1640.2,passed\n")
        XCTAssertEqual(
            SoakCsv.write([sample], timeZone: TimeZone(secondsFromGMT: 0)!),
            "cycle,started,connect_ms,result\n47,2026-12-02T05:06:08.500+00:00,1640.2,passed\n")
    }

    func testAFileIsNamedForTheStartOfTheRun() {
        XCTAssertEqual(
            SoakCsv.fileName(started: Self.start, fileExtension: "csv", timeZone: Self.zone),
            "zaffre-soak-20261201-210241.csv")
        XCTAssertEqual(
            SoakCsv.fileName(started: Self.start, fileExtension: "png", timeZone: Self.zone),
            "zaffre-soak-20261201-210241.png")
    }

    func testTheSummaryCountsTheCyclesAndTheFailuresWithSingularAndPluralNouns() {
        XCTAssertEqual(
            SoakChart.summary(run([500, 1000, nil, 2000])),
            "4 cycles, connect time 500 to 2,000 ms, 1 connection failure, 0 command failures")
        XCTAssertEqual(
            SoakChart.summary(run([601, nil, 1640, nil], commandFailed: [1])),
            "4 cycles, connect time 601 to 1,640 ms, 2 connection failures, 1 command failure")
        XCTAssertEqual(
            SoakChart.summary(run([nil])), "1 cycle, no connect time, 1 connection failure, 0 command failures")
    }

    func testTheSelectedCycleIsDescribedInTwoLines() {
        let columns = SoakChart.columns(run([500, nil, 812, 3561], commandFailed: [3]), limit: 10)

        XCTAssertEqual(SoakChart.callout(columns[0], timeZone: Self.zone).title, "Cycle 1 at 21:02:41")
        XCTAssertEqual(SoakChart.callout(columns[0], timeZone: Self.zone).detail, "500 ms")
        XCTAssertEqual(SoakChart.callout(columns[1], timeZone: Self.zone).title, "Cycle 2 at 21:02:45")
        XCTAssertEqual(SoakChart.callout(columns[1], timeZone: Self.zone).detail, "connection failed")
        XCTAssertEqual(SoakChart.callout(columns[2], timeZone: Self.zone).detail, "812 ms, command failed")
        XCTAssertEqual(SoakChart.callout(columns[3], timeZone: Self.zone).detail, "3,561 ms")
    }

    func testAMergedRunSaysSoInItsCaptionAndDescribesAColumnAsARangeOfCycles() {
        let samples = run((0..<300).map { 600 + Double($0) }, commandFailed: [300])
        let columns = SoakChart.columns(samples, limit: 136)

        XCTAssertEqual(columns.count, 136)
        XCTAssertEqual(
            SoakChart.runCaption(count: 300, limit: 136), "Milliseconds, each point the slowest of up to 3 cycles")
        XCTAssertEqual(SoakChart.runCaption(count: 136, limit: 136), "Milliseconds, for each cycle of the run")
        XCTAssertEqual(SoakChart.callout(columns[135], timeZone: Self.zone).title, "Cycles 299 to 300")
        XCTAssertEqual(SoakChart.callout(columns[135], timeZone: Self.zone).detail, "slowest 899 ms, 1 failed")
    }

    func testACycleNumberOverAThousandHasAComma() {
        let column = SoakColumn(
            firstCycle: 1201, lastCycle: 1208, started: Self.start, connectMs: 3561, connectionFailures: 1,
            commandFailures: 1)

        XCTAssertEqual(SoakChart.callout(column, timeZone: Self.zone).title, "Cycles 1,201 to 1,208")
        XCTAssertEqual(SoakChart.callout(column, timeZone: Self.zone).detail, "slowest 3,561 ms, 2 failed")
    }

    func testTheDistributionNamesItsBandAndTheCyclesItLeavesOut() {
        let samples = run([601, 650, 700, nil])
        let histogram = SoakChart.histogram(samples)

        XCTAssertEqual(SoakChart.distributionCaption(histogram), "Number of cycles in each 10 ms band")
        XCTAssertEqual(
            SoakChart.distributionNote(histogram, count: samples.count),
            "3 of 4 cycles. A cycle that failed before it connected has no connect time.")
        XCTAssertNil(SoakChart.distributionNote(SoakChart.histogram(run([601, 650])), count: 2))
        XCTAssertEqual(
            SoakChart.distributionCaption(SoakChart.histogram(run([nil]))),
            "Number of cycles in each band of connect time")
    }

    func testTheCycleLabelsAreCycle1AndUpToFiveRoundNumbers() {
        func cycles(_ count: Int, limit: Int = 120) -> [Int] {
            SoakChart.cycleLabels(count: count, limit: limit).map(\.cycle)
        }

        XCTAssertEqual(cycles(0), [])
        XCTAssertEqual(cycles(1), [1])
        XCTAssertEqual(cycles(4), [1, 2, 3, 4])
        XCTAssertEqual(cycles(8), [1, 2, 4, 6, 8])
        XCTAssertEqual(cycles(80), [1, 20, 40, 60, 80])
        XCTAssertEqual(cycles(1208), [1, 500, 1000])
        XCTAssertEqual(cycles(10), [1, 2, 4, 6, 8, 10])
        XCTAssertEqual(cycles(11), [1, 5, 10])
    }

    func testACycleLabelIsUnderTheColumnOfItsCycle() {
        let labels = SoakChart.cycleLabels(count: 300, limit: 120)

        XCTAssertEqual(labels.map(\.cycle), [1, 100, 200, 300])
        XCTAssertEqual(labels.map(\.column), [0, 39, 79, 119])
    }

    func testTheBoxOfASelectedColumnIsAtTheBottomOfThePlotWhenItsPointIsUnderItAtTheTop() {
        // A plot 272 wide from 52 and 140 high from 16, and a box 168 by 38.
        let plot = CGRect(x: 52, y: 16, width: 272, height: 140)
        let size = CGSize(width: 168, height: 38)

        // A point low in the left half: the box is to its right, at the top.
        XCTAssertEqual(SoakChart.calloutOrigin(x: 86, y: 138, size: size, plot: plot), CGPoint(x: 94, y: 18))
        // A point at the top of the right half: the box is to its left, at the bottom.
        XCTAssertEqual(SoakChart.calloutOrigin(x: 290, y: 16, size: size, plot: plot), CGPoint(x: 114, y: 116))
        // A column with no connect time has no point to cover.
        XCTAssertEqual(SoakChart.calloutOrigin(x: 290, y: nil, size: size, plot: plot), CGPoint(x: 114, y: 18))
        // The box stays inside the plot when the column is near the middle.
        XCTAssertEqual(SoakChart.calloutOrigin(x: 180, y: 138, size: size, plot: plot), CGPoint(x: 156, y: 18))
        XCTAssertEqual(SoakChart.calloutOrigin(x: 200, y: 138, size: size, plot: plot), CGPoint(x: 52, y: 18))
    }

    func testATapSelectsTheColumnUnderIt() {
        XCTAssertEqual(SoakChart.column(atFraction: 0, of: 4), 0)
        XCTAssertEqual(SoakChart.column(atFraction: 0.26, of: 4), 1)
        XCTAssertEqual(SoakChart.column(atFraction: 0.999, of: 4), 3)
        XCTAssertNil(SoakChart.column(atFraction: 1, of: 4))
        XCTAssertNil(SoakChart.column(atFraction: -0.01, of: 4))
        XCTAssertNil(SoakChart.column(atFraction: 0.5, of: 0))
    }
}
