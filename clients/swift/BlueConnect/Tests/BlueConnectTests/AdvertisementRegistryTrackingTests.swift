// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
import XCTest

/// The packet count, interval, address tracking, and token matches that
/// `AdvertisementRegistry.observe` records for each entry. The registry reads
/// a `TestClock`, so each packet arrives at a known time.
final class AdvertisementRegistryTrackingTests: XCTestCase {
    private let deviceId = "DEVICE"
    private let firstAddress = "AA:AA:AA:AA:AA:01"
    private let secondAddress = "AA:AA:AA:AA:AA:02"
    private let lowKey = Data((1...32).map { UInt8($0) })
    private let highKey = Data((101...132).map { UInt8($0) })

    private func registry(_ clock: TestClock, _ keys: [IdentityKey] = []) -> AdvertisementRegistry {
        let registry = AdvertisementRegistry(rssiLimits: (minDbm: -127, maxDbm: 20), clock: { clock.now })
        registry.identityKeys = keys
        return registry
    }

    /// Does what a platform callback does with one packet, and returns the
    /// entry it was merged into.
    @discardableResult
    private func receive(
        _ registry: AdvertisementRegistry, _ platformId: String, tokens: Data? = nil, status: UInt8 = 0x22,
        details: PacketDetails? = nil
    ) -> Advertisement {
        let state = tokens.map { AdvertisedState(status: status, formatVersion: 0x01, identityTokens: $0) }
        let id = registry.identify(platformId: platformId, state: state)
        registry.observe(
            id: id, platformId: platformId, localName: "fake", isConnectable: true, state: state, dbm: -50,
            details: details)
        return registry.current(id)!
    }

    private func tokens(low: Data? = nil, high: Data? = nil, nonce: UInt8) -> Data {
        let n = Data([nonce, 0, 0, 0])
        let empty = Data(count: BlueConnectConstants.identityTokenLength)
        return (low.map { AdvertisingIdentity.createToken(key: $0, nonce: n) } ?? empty)
            + (high.map { AdvertisingIdentity.createToken(key: $0, nonce: n) } ?? empty)
    }

    func testEachPacketIsCountedFromTheFirst() {
        let clock = TestClock()
        let registry = registry(clock)

        let first = receive(registry, firstAddress)
        clock.advance(0.1)
        receive(registry, firstAddress)
        clock.advance(0.1)
        let third = receive(registry, firstAddress)

        XCTAssertEqual(first.packetCount, 1)
        XCTAssertNil(first.interval)
        XCTAssertEqual(third.packetCount, 3)
        XCTAssertEqual(third.firstSeen, first.timestamp)
    }

    /// The interval is the median of the gaps shorter than 1.5 times the
    /// shortest gap, so one late packet does not move it.
    func testTheIntervalIsTheMedianGap() {
        let clock = TestClock()
        let registry = registry(clock)
        receive(registry, firstAddress)

        var latest: Advertisement?
        for gap in [0.100, 0.104, 0.950, 0.102, 0.106] {
            clock.advance(gap)
            latest = receive(registry, firstAddress)
        }

        XCTAssertEqual(latest?.interval, 103)
    }

    /// A device that advertises every 105 ms, received at 1, 2, 2, 3, 1, and
    /// 2 intervals apart. The median of all six gaps would be 210 ms.
    func testTheIntervalLeavesOutTheGapsOfMissedAdvertisingEvents() {
        let clock = TestClock()
        let registry = registry(clock)
        receive(registry, firstAddress)

        var latest: Advertisement?
        for gap in [0.105, 0.210, 0.210, 0.315, 0.105, 0.210] {
            clock.advance(gap)
            latest = receive(registry, firstAddress)
        }

        XCTAssertEqual(latest?.interval, 105)
    }

    /// The base gap is the second of the nine sorted gaps, 105 ms, so the
    /// 40 ms gap is not the base and the interval stays at 105 ms.
    func testOneShortGapDoesNotSetTheInterval() {
        let clock = TestClock()
        let registry = registry(clock)
        receive(registry, firstAddress)

        var latest: Advertisement?
        for gap in [0.040, 0.105, 0.210, 0.105, 0.105, 0.210, 0.105, 0.105, 0.105] {
            clock.advance(gap)
            latest = receive(registry, firstAddress)
        }

        XCTAssertEqual(latest?.interval, 105)
    }

    /// Each event is reported twice, as an advertisement and then a scan
    /// response 2 ms later. The second packet counts and adds no gap.
    func testAPacketLessThan20MillisecondsAfterTheEventStartIsPartOfTheEvent() {
        let clock = TestClock()
        let registry = registry(clock)
        receive(registry, firstAddress)

        var latest: Advertisement?
        for gap in [0.002, 0.098, 0.002, 0.104, 0.002] {
            clock.advance(gap)
            latest = receive(registry, firstAddress)
        }

        XCTAssertEqual(latest?.packetCount, 6)
        XCTAssertEqual(latest?.interval, 103)
    }

    func testTheIntervalIsTheMedianOfTheLast32Gaps() {
        let clock = TestClock()
        let registry = registry(clock)
        receive(registry, firstAddress)
        for _ in 0..<40 {
            clock.advance(1)
            receive(registry, firstAddress)
        }

        var latest: Advertisement?
        for _ in 0..<32 {
            clock.advance(0.2)
            latest = receive(registry, firstAddress)
        }

        XCTAssertEqual(latest?.interval, 200)
        XCTAssertEqual(latest?.packetCount, 73)
    }

    /// A recognized device keeps its entry at a new address. The address age
    /// starts again, and the count of addresses goes up.
    func testAnAddressChangeResetsTheAddressAge() {
        let clock = TestClock()
        let registry = registry(clock, [IdentityKey(deviceId: deviceId, slot: 1, key: highKey)])
        let first = receive(registry, firstAddress, tokens: tokens(high: highKey, nonce: 1))
        clock.advance(5)
        let same = receive(registry, firstAddress, tokens: tokens(high: highKey, nonce: 1))

        clock.advance(5)
        let moved = receive(registry, secondAddress, tokens: tokens(high: highKey, nonce: 2))
        clock.advance(5)
        let back = receive(registry, firstAddress, tokens: tokens(high: highKey, nonce: 3))

        XCTAssertEqual(same.addressSince, first.timestamp)
        XCTAssertEqual(same.addressesSeen, 1)
        XCTAssertEqual(moved.addressSince, moved.timestamp)
        XCTAssertEqual(moved.addressesSeen, 2)
        XCTAssertEqual(moved.firstSeen, first.timestamp)
        XCTAssertEqual(back.addressSince, back.timestamp)
        XCTAssertEqual(back.addressesSeen, 2)
    }

    func testTheTokenMatchesAreGivenPerSlot() {
        let clock = TestClock()
        let registry = registry(
            clock,
            [
                IdentityKey(deviceId: deviceId, slot: 0, key: lowKey),
                IdentityKey(deviceId: deviceId, slot: 1, key: highKey),
            ])

        let highOnly = receive(registry, firstAddress, tokens: tokens(high: highKey, nonce: 1))
        let both = receive(registry, firstAddress, tokens: tokens(low: lowKey, high: highKey, nonce: 2), status: 0x23)
        let lowOnly = receive(registry, firstAddress, tokens: tokens(low: lowKey, nonce: 3), status: 0x21)

        XCTAssertEqual([highOnly.lowTokenMatches, highOnly.highTokenMatches], [false, true])
        XCTAssertEqual([both.lowTokenMatches, both.highTokenMatches], [true, true])
        XCTAssertEqual([lowOnly.lowTokenMatches, lowOnly.highTokenMatches], [true, false])
        XCTAssertEqual(lowOnly.state?.status, 0x21)
    }

    /// The key of another device does not mark the tokens as matched, even
    /// when it would verify them.
    func testAKeyOfAnotherDeviceDoesNotMatch() {
        let clock = TestClock()
        let registry = registry(clock, [IdentityKey(deviceId: "OTHER", slot: 1, key: highKey)])
        registry.identityKeys = []

        let seen = receive(registry, firstAddress, tokens: tokens(high: highKey, nonce: 1))
        registry.identityKeys = [IdentityKey(deviceId: "OTHER", slot: 1, key: lowKey)]
        let again = receive(registry, firstAddress, tokens: tokens(high: highKey, nonce: 2))

        XCTAssertFalse(seen.highTokenMatches)
        XCTAssertFalse(again.highTokenMatches)
    }

    /// A packet without details keeps the details of the last one that had
    /// them, and a packet without manufacturer data keeps the status.
    func testDetailsAndStatusAreKeptFromTheLastPacketThatHadThem() {
        let clock = TestClock()
        let registry = registry(clock)
        let details = PacketDetails(isLegacy: true, primaryPhy: 1, txPower: 127, addressType: .random)
        receive(registry, firstAddress, tokens: tokens(nonce: 1), status: 0x42, details: details)

        let next = receive(registry, firstAddress)

        XCTAssertEqual(next.details, details)
        XCTAssertEqual(next.state?.status, 0x42)
        XCTAssertEqual(next.state?.formatVersion, 0x01)
    }
}

/// A clock that moves only when a test advances it.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}
