// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import XCTest

@testable import ZaffreSwift

/// `LinkLogBuffer` with small budgets. A numbered line is ten bytes: its
/// number in nine digits and a line feed.
final class LinkLogBufferTests: XCTestCase {
    private func line(_ number: Int) -> Data {
        Data(String(format: "%09d\n", number).utf8)
    }

    private func numbers(_ buffer: LinkLogBuffer) -> [Int] {
        String(decoding: buffer.text, as: UTF8.self).split(separator: "\n").compactMap { Int($0) }
    }

    func testLinesAreKeptInOrderAndUsedIsTheLengthOfTheText() {
        var buffer = LinkLogBuffer(capacity: 100)
        for number in 1...5 {
            buffer.append(line(number))
        }
        XCTAssertEqual(numbers(buffer), [1, 2, 3, 4, 5])
        XCTAssertEqual(buffer.count, 5)
        XCTAssertEqual(buffer.used, 50)
        XCTAssertEqual(buffer.text.count, 50)
    }

    func testTheOldestWholeLinesAreDroppedAtCapacityAndTheTotalIsNeverOverIt() {
        // Room for three lines and half of a fourth.
        var buffer = LinkLogBuffer(capacity: 35)
        var largest = 0
        for number in 1...1000 {
            buffer.append(line(number))
            largest = max(largest, buffer.used)
            XCTAssertEqual(buffer.used, buffer.text.count)
        }
        XCTAssertEqual(numbers(buffer), [998, 999, 1000])
        XCTAssertEqual(buffer.count, 3)
        XCTAssertEqual(buffer.used, 30)
        XCTAssertEqual(largest, 30)
    }

    func testALineOfExactlyTheRoomLeftDropsNothing() {
        var buffer = LinkLogBuffer(capacity: 30)
        for number in 1...3 {
            buffer.append(line(number))
        }
        XCTAssertEqual(numbers(buffer), [1, 2, 3])
        buffer.append(line(4))
        XCTAssertEqual(numbers(buffer), [2, 3, 4])
    }

    func testALongLineDropsAsManyLinesAsItNeeds() {
        var buffer = LinkLogBuffer(capacity: 40)
        for number in 1...4 {
            buffer.append(line(number))
        }
        buffer.append(Data(repeating: 0x41, count: 24) + Data("\n".utf8))
        XCTAssertEqual(buffer.count, 2)
        XCTAssertEqual(buffer.used, 35)
        XCTAssertTrue(String(decoding: buffer.text, as: UTF8.self).hasPrefix("000000004\nAAAA"))
    }

    func testALineLongerThanTheCapacityIsNotKept() {
        var buffer = LinkLogBuffer(capacity: 25)
        buffer.append(line(1))
        buffer.append(Data(repeating: 0x41, count: 26))
        XCTAssertEqual(numbers(buffer), [1])
        XCTAssertEqual(buffer.used, 10)
    }

    func testASmallerCapacityDropsTheOldestLinesAndALargerOneDropsNone() {
        var buffer = LinkLogBuffer(capacity: 100)
        for number in 1...10 {
            buffer.append(line(number))
        }
        buffer.capacity = 45
        XCTAssertEqual(numbers(buffer), [7, 8, 9, 10])
        XCTAssertEqual(buffer.used, 40)
        buffer.capacity = 1000
        XCTAssertEqual(numbers(buffer), [7, 8, 9, 10])
        buffer.append(line(11))
        XCTAssertEqual(numbers(buffer), [7, 8, 9, 10, 11])
    }

    func testRemoveAllEmptiesItAndLinesAreKeptAgainAfterIt() {
        var buffer = LinkLogBuffer(capacity: 35)
        for number in 1...8 {
            buffer.append(line(number))
        }
        buffer.removeAll()
        XCTAssertEqual(buffer.count, 0)
        XCTAssertEqual(buffer.used, 0)
        XCTAssertTrue(buffer.text.isEmpty)
        buffer.append(line(9))
        XCTAssertEqual(numbers(buffer), [9])
    }
}
