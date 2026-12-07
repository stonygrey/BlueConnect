// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import XCTest

final class AdvertisementRegistryIdentityTests: XCTestCase {
    private let deviceId = "DEVICE"
    private let low = 0
    private let high = 1
    private let firstAddress = "AA:AA:AA:AA:AA:01"
    private let secondAddress = "AA:AA:AA:AA:AA:02"
    private let lowKey = Data((1...32).map { UInt8($0) })
    private let highKey = Data((101...132).map { UInt8($0) })

    private func registry(_ keys: [IdentityKey] = []) -> AdvertisementRegistry {
        let registry = AdvertisementRegistry(rssiLimits: (minDbm: -127, maxDbm: 20))
        registry.identityKeys = keys
        return registry
    }

    /// The identity tokens a device would advertise: a valid token in each
    /// slot a key is given for, and zeros in the other.
    private func tokens(low: Data? = nil, high: Data? = nil, nonce: UInt8) -> Data {
        let n = Data([nonce, 0, 0, 0])
        let empty = Data(count: BlueConnectConstants.identityTokenLength)
        return (low.map { AdvertisingIdentity.createToken(key: $0, nonce: n) } ?? empty)
            + (high.map { AdvertisingIdentity.createToken(key: $0, nonce: n) } ?? empty)
    }

    /// Does what a platform callback does with one packet from an address,
    /// with manufacturer data when `tokens` is given. Returns the id the
    /// packet was filed under.
    @discardableResult
    private func receive(_ registry: AdvertisementRegistry, _ platformId: String, _ tokens: Data?) -> String {
        let state = tokens.map { AdvertisedState(status: 0x03, formatVersion: 0x01, identityTokens: $0) }
        let id = registry.identify(platformId: platformId, state: state)
        registry.observe(id: id, platformId: platformId, localName: "fake", isConnectable: true, state: state, dbm: -50)
        return id
    }

    /// A recognized device seen at a second address keeps its id and its one
    /// cache entry, and the entry then holds the new address.
    func testARecognizedDeviceKeepsItsEntryAcrossAnAddressChange() async {
        let registry = registry([IdentityKey(deviceId: deviceId, slot: high, key: highKey)])
        let events = registry.events()

        receive(registry, firstAddress, tokens(high: highKey, nonce: 1))
        receive(registry, secondAddress, tokens(high: highKey, nonce: 2))
        registry.finish()

        XCTAssertEqual(registry.peripherals.count, 1)
        XCTAssertEqual(registry.peripherals.first?.id, deviceId)
        XCTAssertEqual(registry.peripherals.first?.platformId, secondAddress)
        var types: [ScanEventType] = []
        for await event in events {
            types.append(event.type)
        }
        XCTAssertEqual(types, [.added, .updated])
    }

    /// A device that none of the keys recognizes is listed under the id the
    /// platform reported, once for each address.
    func testAnUnrecognizedDeviceIsKeyedByItsAddress() {
        let registry = registry([IdentityKey(deviceId: deviceId, slot: high, key: highKey)])

        receive(registry, firstAddress, tokens(high: lowKey, nonce: 1))
        receive(registry, secondAddress, tokens(high: lowKey, nonce: 2))

        XCTAssertEqual(registry.peripherals.map(\.id).sorted(), [firstAddress, secondAddress])
    }

    /// A packet without tokens is counted for the device that was recognized
    /// at the same address.
    func testAPacketWithoutTokensGoesToTheDeviceRecognizedAtItsAddress() {
        let registry = registry([IdentityKey(deviceId: deviceId, slot: low, key: lowKey)])
        receive(registry, firstAddress, tokens(low: lowKey, nonce: 1))

        let id = receive(registry, firstAddress, nil)

        XCTAssertEqual(id, deviceId)
        XCTAssertEqual(registry.peripherals.count, 1)
        XCTAssertFalse(registry.peripherals[0].identityTokens.isEmpty)
    }

    /// When the key is cleared, the device's next advertisement is listed
    /// under its address and the entry under the device's id is removed.
    func testClearingTheKeyReturnsTheDeviceToItsAddress() {
        let registry = registry([IdentityKey(deviceId: deviceId, slot: high, key: highKey)])
        receive(registry, firstAddress, tokens(high: highKey, nonce: 1))

        registry.identityKeys = []
        receive(registry, firstAddress, tokens(high: highKey, nonce: 1))

        XCTAssertEqual(registry.peripherals.map(\.id), [firstAddress])
    }

    /// When a key is set for a device already listed under its address, the
    /// device's next advertisement is listed under the device's id and the
    /// entry under the address is removed.
    func testSettingTheKeyMovesTheDeviceToItsId() {
        let registry = registry()
        receive(registry, firstAddress, tokens(high: highKey, nonce: 1))

        registry.identityKeys = [IdentityKey(deviceId: deviceId, slot: high, key: highKey)]
        receive(registry, firstAddress, tokens(high: highKey, nonce: 1))

        XCTAssertEqual(registry.peripherals.map(\.id), [deviceId])
    }

    func testWithoutKeysTheIdIsThePlatformId() {
        let id = receive(registry(), firstAddress, tokens(high: highKey, nonce: 1))

        XCTAssertEqual(id, firstAddress)
    }

    /// `current` returns the advertisement from the device's new address
    /// after the device has changed address, which is what a connect
    /// attempt reads.
    func testCurrentFollowsTheDeviceToTheNewAddress() {
        let registry = registry([IdentityKey(deviceId: deviceId, slot: high, key: highKey)])
        let id = receive(registry, firstAddress, tokens(high: highKey, nonce: 1))

        receive(registry, secondAddress, tokens(high: highKey, nonce: 2))

        XCTAssertEqual(registry.current(id)?.platformId, secondAddress)
    }

    /// A device is recognized by the token of either slot, and only when the
    /// token is in the slot its key was given for.
    func testADeviceIsRecognizedByEitherSlot() {
        let registry = registry([
            IdentityKey(deviceId: deviceId, slot: low, key: lowKey),
            IdentityKey(deviceId: deviceId, slot: high, key: highKey),
        ])

        let byLow = receive(registry, "AA:AA:AA:AA:AA:01", tokens(low: lowKey, nonce: 1))
        let byHigh = receive(registry, "AA:AA:AA:AA:AA:02", tokens(high: highKey, nonce: 1))
        let wrongSlot = receive(registry, "AA:AA:AA:AA:AA:03", tokens(low: highKey, high: lowKey, nonce: 1))

        XCTAssertEqual(byLow, deviceId)
        XCTAssertEqual(byHigh, deviceId)
        XCTAssertEqual(wrongSlot, "AA:AA:AA:AA:AA:03")
    }

    func testTwoRegisteredDevicesKeepTheirOwnIds() {
        let registry = registry([
            IdentityKey(deviceId: "FIRST", slot: high, key: highKey),
            IdentityKey(deviceId: "SECOND", slot: high, key: lowKey),
        ])

        let first = receive(registry, firstAddress, tokens(high: highKey, nonce: 1))
        let second = receive(registry, secondAddress, tokens(high: lowKey, nonce: 1))

        XCTAssertEqual(first, "FIRST")
        XCTAssertEqual(second, "SECOND")
        XCTAssertEqual(registry.peripherals.count, 2)
    }

    /// A caller that waits at the first address gets the advertisement from
    /// the second address, and not one from the first address or from
    /// another device.
    func testHeardAtAnotherAddressReturnsTheAdvertisementFromTheNewAddress() async {
        let registry = registry([IdentityKey(deviceId: deviceId, slot: high, key: highKey)])
        receive(registry, firstAddress, tokens(high: highKey, nonce: 1))
        let id = deviceId
        let address = firstAddress
        let waiting = Task { await registry.heardAtAnotherAddress(id, platformId: address) }
        try? await Task.sleep(for: .milliseconds(100))

        receive(registry, firstAddress, tokens(high: highKey, nonce: 2))
        receive(registry, "AA:AA:AA:AA:AA:03", tokens(high: lowKey, nonce: 3))
        receive(registry, secondAddress, tokens(high: highKey, nonce: 4))

        let heard = await waiting.value
        XCTAssertEqual(heard?.id, deviceId)
        XCTAssertEqual(heard?.platformId, secondAddress)
    }

    func testHeardAtAnotherAddressReadsTheCacheFirst() async {
        let registry = registry([IdentityKey(deviceId: deviceId, slot: high, key: highKey)])
        receive(registry, firstAddress, tokens(high: highKey, nonce: 1))
        receive(registry, secondAddress, tokens(high: highKey, nonce: 2))

        let heard = await registry.heardAtAnotherAddress(deviceId, platformId: firstAddress)

        XCTAssertEqual(heard?.platformId, secondAddress)
    }

    func testHeardAtAnotherAddressReturnsNilWhenTheCallerIsCancelled() async {
        let registry = registry([IdentityKey(deviceId: deviceId, slot: high, key: highKey)])
        receive(registry, firstAddress, tokens(high: highKey, nonce: 1))
        let id = deviceId
        let address = firstAddress
        let waiting = Task { await registry.heardAtAnotherAddress(id, platformId: address) }
        try? await Task.sleep(for: .milliseconds(100))

        waiting.cancel()

        let heard = await waiting.value
        XCTAssertNil(heard)
    }

    /// `seenSince` returns at once for a device heard after `since`, returns
    /// when the device is next heard, and gives up after the timeout.
    func testSeenSinceWaitsForTheNextAdvertisement() async {
        let registry = registry()
        receive(registry, firstAddress, nil)

        let recent = await registry.seenSince(firstAddress, Date().addingTimeInterval(-1), timeout: .milliseconds(50))
        XCTAssertTrue(recent)

        let silent = await registry.seenSince(firstAddress, Date().addingTimeInterval(1), timeout: .milliseconds(50))
        XCTAssertFalse(silent)

        let address = firstAddress
        let later = Task { await registry.seenSince(address, Date().addingTimeInterval(1), timeout: .seconds(5)) }
        try? await Task.sleep(for: .milliseconds(100))
        receive(registry, firstAddress, nil)
        let heard = await later.value
        XCTAssertTrue(heard)
    }
}
