// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import XCTest

/// `AdStructures`, `ManufacturerData`, and the status byte of
/// `AdvertisedState`. The packets have the structures, the status byte, and
/// the identity tokens that a Pixel received from kit 2233 (model 3) on
/// 2026-12-02. Their company id and service UUID are the values of
/// `ProductConstants`.
final class AdStructuresTests: XCTestCase {
    /// Flags, then the BlueConnect manufacturer data with status 0x63: the
    /// company id, the status byte, format version 1, and two identity tokens.
    private let advertisingData =
        hex("020106") + hex("15FF") + companyIdBytes + hex("6301") + hex("8DB2644A7B1A525900F419D53963C5FE")
    /// The complete list of 128-bit service UUIDs: the link service.
    private let scanResponse = hex("1107") + serviceUuidBytes
    /// The scan response in registration mode, which adds the complete local name "7030".
    private let registrationScanResponse = hex("1107") + serviceUuidBytes + hex("050937303330")

    func testTheAdvertisingDataHasFlagsAndManufacturerData() {
        let parsed = AdStructures.parse(advertisingData)

        XCTAssertEqual(parsed.structures.map(\.offset), [0, 3])
        XCTAssertEqual(parsed.structures.map(\.type), [0x01, 0xFF])
        XCTAssertEqual(parsed.structures[0].data, Data([0x06]))
        XCTAssertEqual(parsed.structures[1].data.count, 20)
        XCTAssertEqual(parsed.structures[1].end, 25)
        XCTAssertNil(parsed.truncatedAt)
        XCTAssertEqual(parsed.significantLength, 25)
    }

    func testTheScanResponseHasTheServiceUuid() {
        let parsed = AdStructures.parse(scanResponse)

        XCTAssertEqual(parsed.structures.count, 1)
        XCTAssertEqual(parsed.structures[0].type, 0x07)
        XCTAssertEqual(AdStructures.uuid128(parsed.structures[0].data), BlueConnectConstants.linkServiceUuid)
        XCTAssertEqual(parsed.significantLength, 18)
    }

    func testTheRegistrationModeScanResponseAddsTheLocalName() {
        let parsed = AdStructures.parse(registrationScanResponse)

        XCTAssertEqual(parsed.structures.map(\.type), [0x07, 0x09])
        XCTAssertEqual(parsed.structures[1].offset, 18)
        XCTAssertEqual(String(decoding: parsed.structures[1].data, as: UTF8.self), "7030")
        XCTAssertEqual(parsed.significantLength, 24)
    }

    func testAZeroLengthByteEndsTheSignificantPart() {
        let parsed = AdStructures.parse(advertisingData + scanResponse + Data(count: 19))

        XCTAssertEqual(parsed.structures.count, 3)
        XCTAssertNil(parsed.truncatedAt)
        XCTAssertEqual(parsed.significantLength, 43)
    }

    func testAStructureThatRunsPastTheEndIsNotReturned() {
        let parsed = AdStructures.parse(hex("0201060AFF0102"))

        XCTAssertEqual(parsed.structures.map(\.type), [0x01])
        XCTAssertEqual(parsed.truncatedAt, 3)
        XCTAssertEqual(parsed.significantLength, 3)
    }

    func testEmptyInputHasNoStructures() {
        let parsed = AdStructures.parse(Data())

        XCTAssertEqual(parsed.structures, [])
        XCTAssertNil(parsed.truncatedAt)
        XCTAssertEqual(parsed.significantLength, 0)
    }

    func testAJoinedRecordOf43BytesSplitsAt25() {
        let split = AdStructures.splitJoinedRecord(advertisingData + scanResponse + Data(count: 19))

        XCTAssertEqual(split?.advertisingData, advertisingData)
        XCTAssertEqual(split?.scanResponse, scanResponse)
    }

    func testAJoinedRecordOf49BytesSplitsAt25() {
        let split = AdStructures.splitJoinedRecord(advertisingData + registrationScanResponse)

        XCTAssertEqual(split?.advertisingData, advertisingData)
        XCTAssertEqual(split?.scanResponse, registrationScanResponse)
    }

    /// 0, 3, and 25 are all boundaries that keep both parts within 31 bytes.
    func testTheAdvertisingDataAloneDoesNotSplit() {
        XCTAssertNil(AdStructures.splitJoinedRecord(advertisingData))
    }

    func testATruncatedRecordDoesNotSplit() {
        XCTAssertNil(AdStructures.splitJoinedRecord(advertisingData + scanResponse.prefix(5)))
    }

    func testTheManufacturerDataHasTheCompanyIdLittleEndian() {
        let manufacturer = ManufacturerData(hex("3412630100"))

        XCTAssertEqual(manufacturer?.companyId, 0x1234)
        XCTAssertEqual(manufacturer?.payload, hex("630100"))
        XCTAssertNil(ManufacturerData(hex("34")))
    }

    func testTheBlueConnectManufacturerDataGivesStatusVersionAndTokens() {
        let data = AdStructures.parse(advertisingData).structures[1].data
        let manufacturer = ManufacturerData(data)
        let state = manufacturer?.state

        XCTAssertEqual(manufacturer?.companyId, ProductConstants.manufacturerCompanyId)
        XCTAssertEqual(state?.status, 0x63)
        XCTAssertEqual(state?.formatVersion, 0x01)
        XCTAssertEqual(state?.identityTokens, hex("8DB2644A7B1A525900F419D53963C5FE"))
    }

    func testStatus0x22IsModel1WithTheHighSlotPinned() {
        let state = AdvertisedState(status: 0x22, identityTokens: Data())

        XCTAssertEqual(state.model, 1)
        XCTAssertEqual(state.reserved, 0)
        XCTAssertTrue(state.highPinned)
        XCTAssertFalse(state.lowPinned)
        XCTAssertTrue(state.isSecured)
    }

    func testStatus0x63IsModel3WithBothSlotsPinned() {
        let state = AdvertisedState(status: 0x63, identityTokens: Data())

        XCTAssertEqual(state.model, 3)
        XCTAssertEqual(state.reserved, 0)
        XCTAssertTrue(state.highPinned)
        XCTAssertTrue(state.lowPinned)
    }

    func testStatus0x1CHasAllReservedBitsSet() {
        let state = AdvertisedState(status: 0x1C, identityTokens: Data())

        XCTAssertEqual(state.model, 0)
        XCTAssertEqual(state.reserved, 7)
        XCTAssertFalse(state.isSecured)
    }

    func testStatus0x00HasNothingSet() {
        let state = AdvertisedState(status: 0x00, identityTokens: Data())

        XCTAssertEqual(state.model, 0)
        XCTAssertEqual(state.reserved, 0)
        XCTAssertFalse(state.highPinned)
        XCTAssertFalse(state.lowPinned)
        XCTAssertFalse(state.isSecured)
    }

    func testAStatusByteAloneHasNoFormatVersionOrTokens() {
        let state = AdvertisedState.parse(Data([0x22]))

        XCTAssertEqual(state?.status, 0x22)
        XCTAssertNil(state?.formatVersion)
        XCTAssertEqual(state?.identityTokens, Data())
    }
}

/// The two bytes of `ProductConstants.manufacturerCompanyId` in the order
/// manufacturer data has them: the low byte first.
private let companyIdBytes = withUnsafeBytes(of: ProductConstants.manufacturerCompanyId.littleEndian) { Data($0) }

/// The 16 bytes of `ProductConstants.serviceUuid` in the order an AD
/// structure has them: the reverse of their order in the string.
private let serviceUuidBytes = Data(hex(ProductConstants.serviceUuid.replacingOccurrences(of: "-", with: "")).reversed())

/// The bytes of a hex string without separators.
private func hex(_ text: String) -> Data {
    var bytes: [UInt8] = []
    var index = text.startIndex
    while index < text.endIndex {
        let next = text.index(index, offsetBy: 2)
        bytes.append(UInt8(text[index..<next], radix: 16)!)
        index = next
    }
    return Data(bytes)
}
