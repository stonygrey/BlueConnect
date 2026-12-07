// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import XCTest

@testable import ZaffreSwift

/// `LinkLog`, given lines through `take` as its task gives it the lines of
/// `IoLog.lines()`. Each test has a `UserDefaults` suite of its own. A
/// numbered line is a `message` line whose frame starts with its number in
/// four bytes, so that a test can read from the export which lines were kept.
@MainActor
final class LinkLogTests: XCTestCase {
    /// The frame length of a numbered line in the size tests. Its line is
    /// 4,087 bytes of text.
    private static let longFrame = 2000

    private var suite = ""
    private var defaults: UserDefaults!
    private var options: SessionOptions!

    override func setUp() async throws {
        suite = "LinkLogTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        options = SessionOptions()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func take(_ number: Int, into log: LinkLog, frameLength: Int = 4) {
        var frame = Data(count: frameLength)
        frame.replaceSubrange(0..<4, with: withUnsafeBytes(of: UInt32(number).littleEndian) { Data($0) })
        log.take(IoLog.Line(time: Date(), text: IoLog.message("write", type: 0x02, bytes: frame)))
    }

    private func exportedLines(_ log: LinkLog) -> [Substring] {
        let text = String(decoding: log.export(), as: UTF8.self)
        guard !text.isEmpty else { return [] }
        XCTAssertTrue(text.hasSuffix("\n"))
        return text.dropLast().split(separator: "\n", omittingEmptySubsequences: false)
    }

    /// The numbers of the lines in the export, read from the first eight hex
    /// digits of each.
    private func exportedNumbers(_ log: LinkLog) -> [Int] {
        exportedLines(log).compactMap { line in
            guard let hex = line.range(of: " hex=") else { return nil }
            let digits = line[hex.upperBound...].prefix(8)
            let bytes = stride(from: 0, to: 8, by: 2).compactMap { offset in
                UInt32(digits.dropFirst(offset).prefix(2), radix: 16)
            }
            return bytes.count == 4 ? Int(bytes[0] | bytes[1] << 8 | bytes[2] << 16 | bytes[3] << 24) : nil
        }
    }

    func testTheSwitchIsOnAndTheSizeIs8MBWithNothingStored() {
        let log = LinkLog(options: options, defaults: defaults)
        XCTAssertTrue(log.isEnabled)
        XCTAssertEqual(log.capacity, .mb8)
        XCTAssertEqual(log.capacity.bytes, 8 * 1024 * 1024)
        XCTAssertEqual(log.used, 0)
        XCTAssertEqual(log.lineCount, 0)
        XCTAssertTrue(options.current.logPlaintext)

        take(1, into: log)
        XCTAssertEqual(exportedNumbers(log), [1])
    }

    func testNothingIsKeptWhileTheSwitchIsOff() {
        let log = LinkLog(options: options, defaults: defaults)
        log.setEnabled(false)
        XCTAssertFalse(options.current.logPlaintext)

        take(1, into: log)
        take(2, into: log)
        XCTAssertFalse(log.isEnabled)
        XCTAssertEqual(log.used, 0)
        XCTAssertEqual(log.lineCount, 0)
        XCTAssertTrue(log.export().isEmpty)
    }

    func testLinesAreKeptInOrderWhileTheSwitchIsOn() {
        let log = LinkLog(options: options, defaults: defaults)
        for number in 1...5 {
            take(number, into: log)
        }
        XCTAssertEqual(exportedNumbers(log), [1, 2, 3, 4, 5])
        XCTAssertEqual(log.lineCount, 5)
        XCTAssertEqual(log.used, log.export().count)
    }

    func testTurningTheSwitchOffKeepsTheLinesAndAddsNoMore() {
        let log = LinkLog(options: options, defaults: defaults)
        take(1, into: log)
        log.setEnabled(false)
        take(2, into: log)
        XCTAssertEqual(exportedNumbers(log), [1])
        XCTAssertFalse(options.current.logPlaintext)

        log.setEnabled(true)
        take(3, into: log)
        XCTAssertEqual(exportedNumbers(log), [1, 3])
        XCTAssertTrue(options.current.logPlaintext)
    }

    func testTheOldestWholeLinesAreDroppedAtTheSizeAndTheTotalIsNeverOverIt() {
        let log = LinkLog(options: options, defaults: defaults)
        log.setCapacity(.mb2)
        let count = 700
        var largest = 0
        for number in 1...count {
            take(number, into: log, frameLength: Self.longFrame)
            largest = max(largest, log.used)
        }
        // Every line is the same length, so the lines kept are the newest
        // ones that fit, and one more would not.
        let lineLength = log.export().count / log.lineCount
        let kept = LinkLog.Capacity.mb2.bytes / lineLength
        XCTAssertLessThan(kept, count)
        XCTAssertEqual(exportedNumbers(log), Array((count - kept + 1)...count))
        XCTAssertEqual(log.used, kept * lineLength)
        XCTAssertEqual(log.export().count, kept * lineLength)
        XCTAssertEqual(largest, kept * lineLength)
        XCTAssertLessThanOrEqual(largest, LinkLog.Capacity.mb2.bytes)
    }

    func testASmallerSizeDropsTheOldestLinesAndALargerOneDropsNone() {
        let log = LinkLog(options: options, defaults: defaults)
        let count = 700
        for number in 1...count {
            take(number, into: log, frameLength: Self.longFrame)
        }
        XCTAssertEqual(log.lineCount, count)
        let lineLength = log.used / count

        log.setCapacity(.mb2)
        let kept = LinkLog.Capacity.mb2.bytes / lineLength
        XCTAssertEqual(log.capacity, .mb2)
        XCTAssertEqual(log.lineCount, kept)
        XCTAssertEqual(log.used, kept * lineLength)
        XCTAssertEqual(exportedNumbers(log), Array((count - kept + 1)...count))

        log.setCapacity(.mb32)
        XCTAssertEqual(log.capacity, .mb32)
        XCTAssertEqual(log.lineCount, kept)
        XCTAssertEqual(log.used, kept * lineLength)
    }

    func testTheFiveSizesAre2To32MB() {
        XCTAssertEqual(LinkLog.Capacity.allCases.map(\.bytes), [2, 4, 8, 16, 32].map { $0 * 1024 * 1024 })
        XCTAssertEqual(LinkLog.Capacity.allCases.map(\.title), ["2 MB", "4 MB", "8 MB", "16 MB", "32 MB"])
        let log = LinkLog(options: options, defaults: defaults)
        for capacity in LinkLog.Capacity.allCases {
            log.setCapacity(capacity)
            XCTAssertEqual(log.capacity, capacity)
        }
    }

    func testClearEmptiesIt() {
        let log = LinkLog(options: options, defaults: defaults)
        take(1, into: log)
        take(2, into: log)
        log.clear()
        XCTAssertTrue(log.isEnabled)
        XCTAssertEqual(log.used, 0)
        XCTAssertEqual(log.lineCount, 0)
        XCTAssertTrue(log.export().isEmpty)

        take(3, into: log)
        XCTAssertEqual(exportedNumbers(log), [3])
    }

    func testEachExportedLineIsTheTimeASpaceTheLineAndALineFeed() throws {
        let log = LinkLog(options: options, defaults: defaults)
        let time = Date(timeIntervalSince1970: 1_796_086_931.125)
        let texts = [
            IoLog.plain("write", bytes: Data([0x08, 0x01])),
            IoLog.message("write", type: 0x02, bytes: Data([0x02, 0xAA, 0xBB])),
            IoLog.segment("write", seq: 3, flags: SegmentHeader.start | SegmentHeader.end, bytes: Data([0x33, 0x02, 0xAA, 0xBB])),
            IoLog.segment("read", seq: 4, flags: SegmentHeader.start, bytes: Data([0x41, 0x02])),
        ]
        for text in texts {
            log.take(IoLog.Line(time: time, text: text))
        }

        let expected = texts.map { "\(LinkLog.timeText(time)) \($0)\n" }.joined()
        XCTAssertEqual(String(decoding: log.export(), as: UTF8.self), expected)
        XCTAssertEqual(log.lineCount, 4)
        XCTAssertEqual(log.used, expected.utf8.count)

        // Four digits of the year to seven decimal places of the second,
        // then the offset from UTC with a sign and a colon.
        let form = /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}[+-]\d{2}:\d{2}/
        for line in exportedLines(log) {
            let space = try XCTUnwrap(line.firstIndex(of: " "))
            XCTAssertNotNil(line[..<space].wholeMatch(of: form))
            XCTAssertTrue(line[line.index(after: space)...].hasPrefix("_BLE_IO "))
        }
    }

    func testTheTimeIsLocalWithSevenDecimalPlacesAndTheOffset() throws {
        // 2026-12-01 01:02:11.125 UTC.
        let time = Date(timeIntervalSince1970: 1_796_086_931.125)
        XCTAssertEqual(
            LinkLog.timeText(time, in: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))),
            "2026-11-30T17:02:11.1250000-08:00")
        XCTAssertEqual(
            LinkLog.timeText(time, in: try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))),
            "2026-12-01T06:32:11.1250000+05:30")
        XCTAssertEqual(LinkLog.timeText(time, in: try XCTUnwrap(TimeZone(identifier: "UTC"))), "2026-12-01T01:02:11.1250000+00:00")
    }

    func testTheFileNameIsTheLocalTimeOfTheExport() throws {
        let time = Date(timeIntervalSince1970: 1_796_086_931.125)
        XCTAssertEqual(
            LinkLog.fileName(at: time, in: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))),
            "zaffre-link-20261130-170211.log")
    }

    func testTheUsageLineGivesKilobytesBelow1MBAndMegabytesFromThere() {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(LinkLog.usage(used: 0, capacity: .mb8, lines: 0, locale: locale), "0 KB of 8 MB used, 0 lines")
        XCTAssertEqual(LinkLog.usage(used: 104, capacity: .mb2, lines: 1, locale: locale), "0 KB of 2 MB used, 1 line")
        XCTAssertEqual(LinkLog.usage(used: 500 * 1024, capacity: .mb8, lines: 2500, locale: locale), "500 KB of 8 MB used, 2,500 lines")
        XCTAssertEqual(
            LinkLog.usage(used: 1_258_291, capacity: .mb8, lines: 7412, locale: locale), "1.2 MB of 8 MB used, 7,412 lines")
        XCTAssertEqual(
            LinkLog.usage(used: 32 * 1024 * 1024, capacity: .mb32, lines: 300_000, locale: locale),
            "32.0 MB of 32 MB used, 300,000 lines")
    }

    func testTheSwitchAndTheSizeAreStoredAndReadByTheNextLinkLog() {
        let first = LinkLog(options: options, defaults: defaults)
        first.setCapacity(.mb16)
        first.setEnabled(false)

        let nextOptions = SessionOptions()
        let next = LinkLog(options: nextOptions, defaults: defaults)
        XCTAssertFalse(next.isEnabled)
        XCTAssertEqual(next.capacity, .mb16)
        XCTAssertFalse(nextOptions.current.logPlaintext)
        take(1, into: next)
        XCTAssertEqual(next.lineCount, 0)

        next.setEnabled(true)
        let last = LinkLog(options: SessionOptions(), defaults: defaults)
        XCTAssertTrue(last.isEnabled)
        XCTAssertEqual(last.capacity, .mb16)
    }

    func testAStoredSizeThatIsNotOneOfTheFiveIsReadAs8MB() {
        defaults.set(6, forKey: LinkLog.capacityKey)
        let log = LinkLog(options: options, defaults: defaults)
        XCTAssertEqual(log.capacity, .mb8)
    }
}
