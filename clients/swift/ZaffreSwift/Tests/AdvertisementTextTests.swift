// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import XCTest

@testable import ZaffreSwift

/// `AdvertisementText`, which writes the expanded device row and the
/// Advertisement page from an `Advertisement` as CoreBluetooth fills it.
final class AdvertisementTextTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let tokens = Data([
        0x9C, 0x4E, 0x07, 0xD2, 0x51, 0xA8, 0x3F, 0xE6, 0x0B, 0x77, 0xC1, 0x5D, 0x28, 0xE4, 0x90, 0x1A,
    ])

    /// Kit 7030 (model 1) with the high slot pinned and matched, heard 1,284
    /// times over 134 s at one identifier.
    private func advertisement(
        status: UInt8? = 0x22, highMatches: Bool = true, fields: ParsedAdvertisementFields? = nil
    ) -> Advertisement {
        let state = status.map { AdvertisedState(status: $0, formatVersion: 1, identityTokens: tokens) }
        return Advertisement(
            id: "AEFFF50F7461F6BC", platformId: "5D1C0E7A-0000-4000-8000-000000000001", localName: "\(ProductConstants.deviceName) 7030",
            isConnectable: true, isSecured: true, model: 1, identityTokens: tokens,
            rssi: Rssi(valueDbm: -56, minDbm: -71, maxDbm: -49), timestamp: start.addingTimeInterval(134),
            state: state, packetCount: 1284, firstSeen: start, addressSince: start, addressesSeen: 4, interval: 105,
            highTokenMatches: highMatches, details: fields.map { PacketDetails(parsedFields: $0) })
    }

    private func fields(name: String? = "7030", manufacturer: Data? = nil, txPower: Int? = nil)
        -> ParsedAdvertisementFields
    {
        ParsedAdvertisementFields(
            manufacturerData: manufacturer, serviceUuids: [BlueConnectConstants.linkServiceUuid], localName: name,
            txPowerLevel: txPower)
    }

    func testDurations() {
        XCTAssertEqual(AdvertisementText.duration(0), "0 s")
        XCTAssertEqual(AdvertisementText.duration(59.9), "59 s")
        XCTAssertEqual(AdvertisementText.duration(134), "2 min 14 s")
        XCTAssertEqual(AdvertisementText.duration(3780), "1 h 3 min")
    }

    func testRecognizedBy() {
        XCTAssertEqual(AdvertisementText.recognizedBy(low: true, high: false), "Low")
        XCTAssertEqual(AdvertisementText.recognizedBy(low: false, high: true), "High")
        XCTAssertEqual(AdvertisementText.recognizedBy(low: true, high: true), "High, low")
        XCTAssertEqual(AdvertisementText.recognizedBy(low: false, high: false), "None")
    }

    func testModelAndSlots() {
        XCTAssertEqual(AdvertisementText.model(1), modelText(1))
        XCTAssertEqual(AdvertisementText.model(0), "0")
        XCTAssertEqual(AdvertisementText.model(6), modelText(6))
        XCTAssertEqual(AdvertisementText.slotsPinned(AdvertisedState(status: 0x22, identityTokens: Data())), "High")
        XCTAssertEqual(AdvertisementText.slotsPinned(AdvertisedState(status: 0x21, identityTokens: Data())), "Low")
        XCTAssertEqual(AdvertisementText.slotsPinned(AdvertisedState(status: 0x63, identityTokens: Data())), "High, low")
        XCTAssertEqual(AdvertisementText.slotsPinned(AdvertisedState(status: 0x40, identityTokens: Data())), "None")
    }

    func testTheSummaryRowsOfTheRegistrationModeDevice() {
        let rows = AdvertisementText.summaryRows(advertisement(fields: fields()), now: start.addingTimeInterval(134))

        XCTAssertEqual(
            rows.map(\.label),
            [
                "Identifier", "Identifier age", "Recognized by", "Model", "Slots pinned", "Registration mode", "Packet",
                "Interval", "RSSI",
            ])
        XCTAssertEqual(rows[0].value, "5D1C0E7A-0000-4000-8000-000000000001")
        XCTAssertTrue(rows[0].isMonospaced)
        XCTAssertEqual(rows[1].value, "2 min 14 s")
        XCTAssertEqual(rows[2].value, "High")
        XCTAssertEqual(rows[3].value, modelText(1))
        XCTAssertEqual(rows[4].value, "High")
        XCTAssertEqual(rows[5].value, "On")
        XCTAssertEqual(rows[6].value, "connectable")
        XCTAssertEqual(rows[7].value, "105 ms")
        XCTAssertEqual(rows[8].value, "-56 dBm (-71 to -49)")
    }

    /// CoreBluetooth reports no address type, so neither the summary nor the
    /// Identity section has an Address type row.
    func testNoRowGivesAnAddressType() {
        let ad = advertisement(fields: fields())

        XCTAssertFalse(AdvertisementText.summaryRows(ad, now: start).contains { $0.label == "Address type" })
        XCTAssertFalse(AdvertisementText.identityRows(ad, now: start).contains { $0.label == "Address type" })
    }

    /// Rows the advertisement cannot fill are left out: no status before the
    /// manufacturer data, no registration mode without the parsed fields.
    func testUnknownRowsAreLeftOut() {
        let rows = AdvertisementText.summaryRows(advertisement(status: nil), now: start)

        XCTAssertEqual(rows.map(\.label), ["Identifier", "Identifier age", "Recognized by", "Packet", "Interval", "RSSI"])
    }

    func testRegistrationModeIsOffWithoutAName() {
        let rows = AdvertisementText.summaryRows(advertisement(fields: fields(name: nil)), now: start)

        XCTAssertEqual(rows.first { $0.label == "Registration mode" }?.value, "Off")
    }

    func testTheReceptionRows() {
        let rows = AdvertisementText.receptionRows(
            advertisement(fields: fields(txPower: 8)), now: start.addingTimeInterval(134.1),
            locale: Locale(identifier: "en_US"))

        XCTAssertEqual(rows.map(\.label), ["RSSI", "Interval", "Packets", "Last packet", "Connectable", "TX power"])
        XCTAssertEqual(rows[0].value, "-56 dBm (-71 to -49)")
        XCTAssertEqual(rows[1].value, "105 ms")
        XCTAssertEqual(rows[2].value, "1,284 in 2 min 14 s")
        XCTAssertEqual(rows[3].value, "0.1 s")
        XCTAssertEqual(rows[4].value, "Yes")
        XCTAssertEqual(rows[5].value, "8 dBm")
    }

    func testTheIdentityRowsUseTheIdentifier() {
        let recognized = AdvertisementText.identityRows(advertisement(), now: start.addingTimeInterval(134))
        let unrecognized = AdvertisementText.identityRows(advertisement(highMatches: false), now: start)

        XCTAssertEqual(
            recognized.map(\.label), ["Device id", "Recognized by", "Identifier", "Identifier age", "Identifiers seen"])
        XCTAssertEqual(recognized[0].value, "AEFFF50F7461F6BC")
        XCTAssertEqual(recognized[1].value, "High")
        XCTAssertEqual(recognized[3].value, "2 min 14 s")
        XCTAssertEqual(recognized[4].value, "4")
        XCTAssertEqual(unrecognized[1].value, "None")
    }

    func testTheBlueConnectManufacturerDataIsDecoded() {
        let data = companyIdBytes + Data([0x22, 0x01]) + tokens
        let text = AdvertisementText.manufacturer(data, advertisement: advertisement())
        let model = modelText(1)

        XCTAssertEqual(text?.companyId, companyIdText)
        XCTAssertEqual(text?.status, 0x22)
        XCTAssertEqual(
            text?.statusLines.map(\.text), ["Model " + model, "Reserved, 0", "High pinned", "Low empty"])
        XCTAssertEqual(text?.formatVersion, "1")
        XCTAssertEqual(text?.tokens.map(\.nonce), ["9C 4E 07 D2", "0B 77 C1 5D"])
        XCTAssertEqual(text?.tokens.map(\.tag), ["51 A8 3F E6", "28 E4 90 1A"])
        XCTAssertEqual(text?.tokens.map(\.verdict), ["No match", "Match"])
        XCTAssertNil(text?.rest)
    }

    func testAPinnedSlotWithoutAMatchSaysNoMatch() {
        let data = companyIdBytes + Data([0x63, 0x01]) + tokens
        let text = AdvertisementText.manufacturer(data, advertisement: advertisement(highMatches: false))

        XCTAssertEqual(text?.tokens.map(\.verdict), ["No match", "No match"])
    }

    func testOtherManufacturerDataIsShownAsHex() {
        let other = AdvertisementText.manufacturer(Data([0x4C, 0x00, 0x02, 0x15]), advertisement: advertisement())
        let short = AdvertisementText.manufacturer(companyIdBytes + Data([0x22]), advertisement: advertisement())

        XCTAssertEqual(other?.companyId, "0x004C")
        XCTAssertEqual(other?.rest, "02 15")
        XCTAssertNil(other?.status)
        XCTAssertEqual(short?.companyId, companyIdText)
        XCTAssertEqual(short?.rest, "22")
        XCTAssertNil(AdvertisementText.manufacturer(companyIdBytes.prefix(1), advertisement: advertisement()))
    }
}

/// The two bytes of `ProductConstants.manufacturerCompanyId` in the order
/// manufacturer data has them: the low byte first.
private let companyIdBytes = withUnsafeBytes(of: ProductConstants.manufacturerCompanyId.littleEndian) { Data($0) }

/// `ProductConstants.manufacturerCompanyId` as `ManufacturerText.companyId`
/// has it: "0x" and four upper-case hex digits.
private let companyIdText = String(format: "0x%04X", ProductConstants.manufacturerCompanyId)

/// The text of a model code: the code, then a comma, a space, and the name
/// when `ProductConstants.models` lists the code.
private func modelText(_ code: Int) -> String {
    ProductConstants.models[code].map { "\(code), \($0)" } ?? "\(code)"
}
