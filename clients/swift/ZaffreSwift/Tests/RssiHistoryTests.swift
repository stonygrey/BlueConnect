// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import XCTest

@testable import ZaffreSwift

/// `RssiHistory` and `RssiColours`. Times are seconds after `start`.
final class RssiHistoryTests: XCTestCase {
    private static let start = Date(timeIntervalSinceReferenceDate: 818_000_000)

    private func at(_ seconds: Double) -> Date {
        Self.start.addingTimeInterval(seconds)
    }

    private func heard(_ devices: (String, Int, Double)...) -> [(id: String, dbm: Int, at: Date)] {
        devices.map { (id: $0.0, dbm: $0.1, at: at($0.2)) }
    }

    func testAReadingIsTakenForEachDeviceOnceASecond() {
        var history = RssiHistory()
        XCTAssertTrue(history.record(now: at(0), heard: heard(("a", -56, -0.1), ("b", -71, -0.2))))
        XCTAssertFalse(history.record(now: at(0.5), heard: heard(("a", -40, 0.4))))
        XCTAssertTrue(history.record(now: at(1), heard: heard(("a", -58, 0.9), ("b", -70, 0.8))))

        XCTAssertEqual(history.devices["a"], [RssiReading(at: at(0), dbm: -56), RssiReading(at: at(1), dbm: -58)])
        XCTAssertEqual(history.devices["b"], [RssiReading(at: at(0), dbm: -71), RssiReading(at: at(1), dbm: -70)])
        XCTAssertEqual(history.taken, at(1))
    }

    func testACallWithinASecondOfTheLastReadingsChangesNothing() {
        var history = RssiHistory()
        history.record(now: at(0), heard: heard(("a", -56, 0)))
        let before = history

        XCTAssertFalse(history.record(now: at(0.9), heard: heard(("a", -40, 0.8))))
        XCTAssertEqual(history, before)
    }

    func testADeviceThatHasNotAdvertisedSinceTheLastReadingsGetsNoReading() {
        var history = RssiHistory()
        history.record(now: at(0), heard: heard(("a", -56, -0.1)))
        history.record(now: at(1), heard: heard(("a", -56, -0.1)))

        XCTAssertEqual(history.devices["a"]?.count, 1)
    }

    func testAReadingOlderThanTheWindowIsDroppedAndADeviceWithNoneLeftIsNotListed() {
        var history = RssiHistory()
        history.record(now: at(0), heard: heard(("a", -56, 0), ("b", -71, 0)))
        history.record(now: at(30), heard: heard(("a", -57, 30)))
        history.record(now: at(60.5), heard: heard(("a", -58, 60)))

        XCTAssertEqual(history.devices["a"], [RssiReading(at: at(30), dbm: -57), RssiReading(at: at(60.5), dbm: -58)])
        XCTAssertNil(history.devices["b"])
    }

    func testAReadingExactlyAsOldAsTheWindowIsKept() {
        var history = RssiHistory()
        history.record(now: at(0), heard: heard(("a", -56, 0)))
        history.record(now: at(60), heard: heard(("a", -57, 59)))

        XCTAssertEqual(history.devices["a"]?.count, 2)
    }

    func testADeviceGetsTheLowestFreeColourAndKeepsItWhileOthersAreToggled() {
        var colours = RssiColours()
        for id in ["a", "b", "c"] {
            colours.toggle(id)
        }
        XCTAssertEqual(["a", "b", "c"].map { colours.slot(of: $0) }, [0, 1, 2])

        colours.toggle("a")
        XCTAssertNil(colours.slot(of: "a"))
        XCTAssertEqual(colours.slot(of: "b"), 1)

        colours.toggle("d")
        XCTAssertEqual(colours.slot(of: "d"), 0)
        XCTAssertEqual(colours.slot(of: "c"), 2)
    }

    func testANinthDeviceTakesTheColourOfTheDeviceThatWasColouredFirst() {
        var colours = RssiColours()
        for id in ["a", "b", "c", "d", "e", "f", "g", "h"] {
            colours.toggle(id)
        }

        colours.toggle("i")

        XCTAssertNil(colours.slot(of: "a"))
        XCTAssertEqual(colours.slot(of: "i"), 0)
        XCTAssertEqual(colours.slot(of: "b"), 1)
        XCTAssertEqual(colours.slot(of: "h"), 7)
    }

    func testEachThemeHasAColourForEverySlot() {
        XCTAssertEqual(RssiColours.light.count, RssiColours.slots)
        XCTAssertEqual(RssiColours.dark.count, RssiColours.slots)
        XCTAssertEqual(RssiColours.light.first, 0x257de0)
        XCTAssertEqual(RssiColours.dark.last, 0xeb6263)
    }
}
