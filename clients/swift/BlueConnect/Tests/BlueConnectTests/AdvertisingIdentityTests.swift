// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import XCTest

final class AdvertisingIdentityTests: XCTestCase {
    private let nonce = Data([0x10, 0x20, 0x30, 0x40])
    private let tokenLength = BlueConnectConstants.identityTokenLength

    private func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }

    private func bytes(_ hex: String) -> Data {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return data
    }

    private func registrationKey() throws -> Data {
        try XCTUnwrap(AdvertisingIdentity.deriveKey(identity: try .generate(), peerPublicKey: try LinkIdentity.generate().publicKey))
    }

    /// The client and the device derive the same key from opposite halves of
    /// the registration.
    func testDeriveKeyFromEitherSideIsTheSameKey() throws {
        let client = try LinkIdentity.generate()
        let device = try LinkIdentity.generate()
        let clientKey = AdvertisingIdentity.deriveKey(identity: client, peerPublicKey: device.publicKey)
        let deviceKey = AdvertisingIdentity.deriveKey(identity: device, peerPublicKey: client.publicKey)
        XCTAssertNotNil(clientKey)
        XCTAssertEqual(clientKey, deviceKey)
    }

    /// A fixed vector from the RFC 7748 section 6.1 key pairs. The firmware
    /// computes the same bytes in C. A change to the HKDF inputs or to the
    /// token layout fails this test.
    func testDeriveKeyAndTokenMatchTheFixedVector() throws {
        let alice = try LinkIdentity(privateKey: bytes("77076D0A7318A57D3C16C17251B26645DF4C2F87EBC0992AB177FBA51DB92C2A"))
        let bobPublic = bytes("DE9EDB7D7B7DC1B4D35B61C2ECE435373F8343C85B78674DADFC7E146F882B4F")
        let key = try XCTUnwrap(AdvertisingIdentity.deriveKey(identity: alice, peerPublicKey: bobPublic))
        let token = AdvertisingIdentity.createToken(key: key, nonce: nonce)
        XCTAssertEqual(hex(key), "3DE8821907D628A2449FF0D9A476D55F2C2D68EB92610E60A1260AB72953589C")
        XCTAssertEqual(hex(token), "1020304023EB49BE")
    }

    func testDeriveKeyRefusesAnAllZeroPeerKey() throws {
        XCTAssertNil(AdvertisingIdentity.deriveKey(identity: try .generate(), peerPublicKey: Data(count: 32)))
    }

    /// A token is recognized in its own slot only.
    func testATokenInTheLowSlotMatchesLowAndNotHigh() throws {
        let key = try registrationKey()
        let tokens = AdvertisingIdentity.createToken(key: key, nonce: nonce) + Data((0..<tokenLength).map { _ in UInt8.random(in: 0...255) })
        XCTAssertTrue(IdentityKey(deviceId: "", slot: 0, key: key).matches(tokens))
        XCTAssertFalse(IdentityKey(deviceId: "", slot: 1, key: key).matches(tokens))
    }

    func testATokenFromAnotherRegistrationDoesNotMatch() throws {
        let device = try LinkIdentity.generate()
        let key = try XCTUnwrap(AdvertisingIdentity.deriveKey(identity: try .generate(), peerPublicKey: device.publicKey))
        let otherKey = try XCTUnwrap(AdvertisingIdentity.deriveKey(identity: try .generate(), peerPublicKey: device.publicKey))
        let tokens = Data(count: tokenLength) + AdvertisingIdentity.createToken(key: key, nonce: nonce)
        XCTAssertFalse(IdentityKey(deviceId: "", slot: 1, key: otherKey).matches(tokens))
    }

    func testAnAdvertisementWithoutTokensMatchesNothing() throws {
        XCTAssertFalse(IdentityKey(deviceId: "", slot: 0, key: try registrationKey()).matches(Data()))
    }

    func testParseOfAVersionOnePayloadYieldsTheStatusAndBothTokens() throws {
        var payload = Data([BlueConnectConstants.highPrivilegeRegisteredFlag, BlueConnectConstants.advertisementFormatVersion])
        payload.append(contentsOf: (2..<(2 + 2 * tokenLength)).map { UInt8($0) })
        let state = try XCTUnwrap(AdvertisedState.parse(payload))
        XCTAssertTrue(state.isSecured)
        XCTAssertEqual(state.identityTokens, payload.dropFirst(2))
    }

    /// The status byte of a firmware without tokens still parses.
    func testParseOfAStatusByteAloneYieldsTheStatusAndNoTokens() throws {
        let state = try XCTUnwrap(AdvertisedState.parse(Data([0x00])))
        XCTAssertFalse(state.isSecured)
        XCTAssertTrue(state.identityTokens.isEmpty)
        XCTAssertNil(AdvertisedState.parse(Data()))
    }

    /// The model code is bits 7 to 5 of the status byte, and the registration state
    /// is bits 0 and 1. Each is read without regard to the other.
    func testParseReadsTheModelCodeWithEachSlotState() throws {
        let cases: [(status: UInt8, model: Int, secured: Bool)] = [
            (0x00, 0, false), (0x01, 0, true), (0x02, 0, true), (0x03, 0, true),
            (0x20, 1, false), (0x41, 2, true), (0x62, 3, true), (0xE3, 7, true),
        ]
        for (status, model, secured) in cases {
            let state = try XCTUnwrap(AdvertisedState.parse(Data([status, BlueConnectConstants.advertisementFormatVersion])))
            XCTAssertEqual(state.model, model, "status \(status)")
            XCTAssertEqual(state.isSecured, secured, "status \(status)")
        }
    }

    /// Bits 4 to 2 of the status byte are reserved. They change neither the
    /// model code nor the registration state.
    func testParseIgnoresTheReservedStatusBits() throws {
        let cases: [(status: UInt8, model: Int, secured: Bool)] = [
            (0x1C, 0, false), (0x5D, 2, true), (0x7C, 3, false),
        ]
        for (status, model, secured) in cases {
            let state = try XCTUnwrap(AdvertisedState.parse(Data([status, BlueConnectConstants.advertisementFormatVersion])))
            XCTAssertEqual(state.model, model, "status \(status)")
            XCTAssertEqual(state.isSecured, secured, "status \(status)")
        }
    }

    /// The device id depends only on the device's public key, so every tier
    /// and every client derives the same one.
    func testTheDeviceIdComesFromTheDevicePublicKey() throws {
        let key = try LinkIdentity.generate().publicKey
        let other = try LinkIdentity.generate().publicKey
        let id = AdvertisingIdentity.deviceId(key)
        XCTAssertEqual(id.count, 16)
        XCTAssertEqual(id, AdvertisingIdentity.deviceId(key))
        XCTAssertNotEqual(id, AdvertisingIdentity.deviceId(other))
    }
}
