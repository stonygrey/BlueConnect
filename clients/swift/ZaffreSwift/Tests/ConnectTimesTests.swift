// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import XCTest

@testable import ZaffreSwift

/// `ConnectTimes`, which has the Min, Average, and Max connect rows of the
/// soak page. `SoakLoop` records nothing for a cycle that failed before it
/// connected, so such a cycle is a step with no call in these tests.
final class ConnectTimesTests: XCTestCase {
    func testNothingIsRecordedBeforeTheFirstConnect() {
        let times = ConnectTimes()

        XCTAssertEqual(times.count, 0)
        XCTAssertNil(times.shortest)
        XCTAssertNil(times.average)
        XCTAssertNil(times.longest)
    }

    func testAConnectThatFollowsAFailedCycleIsAveragedOverTheConnectsOnly() {
        var times = ConnectTimes()
        // Cycle 1 failed before it connected. Cycle 2 connected in 800 ms.
        times.record(800)

        XCTAssertEqual(times.average, 800)

        // Cycle 3 failed. Cycle 4 connected in 600 ms. The mean of the two
        // connect times is 700 ms. Divided by the four cycles it would be 350.
        times.record(600)

        XCTAssertEqual(times.count, 2)
        XCTAssertEqual(times.average, 700)
    }

    func testTheShortestAndTheLongestConnectTimeAreKept() {
        var times = ConnectTimes()
        for milliseconds in [812.5, 601, 1640.2, 700] {
            times.record(milliseconds)
        }

        XCTAssertEqual(times.shortest, 601)
        XCTAssertEqual(times.longest, 1640.2)
        XCTAssertEqual(times.average ?? 0, 938.425, accuracy: 0.0001)
    }
}
