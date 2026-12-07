// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation

/// One label and value of the expanded device row or the Advertisement page.
struct AdvertisementRow: Equatable, Identifiable {
    let label: String
    let value: String
    /// True for an id, which is drawn in a monospaced font.
    var isMonospaced = false

    var id: String { label }
}

/// The decoded BlueConnect manufacturer data of the Advertised fields section.
struct ManufacturerText: Equatable {
    /// One line under the status bits: the bits it describes, and their
    /// value, such as "Model 1, nRF52840" or "High pinned".
    struct StatusLine: Equatable {
        let bits: String
        let text: String
    }

    /// One identity token: its nonce and tag in hex, and "Match" or
    /// "No match".
    struct Token: Equatable {
        let title: String
        let nonce: String
        let tag: String
        let verdict: String
        /// True when one of the app's registrations verifies the tag.
        let matches: Bool
    }

    let companyId: String
    /// The status byte, drawn as eight bit cells; nil when the data is not
    /// BlueConnect manufacturer data of the full length.
    let status: UInt8?
    let statusLines: [StatusLine]
    let formatVersion: String?
    let tokens: [Token]
    /// The bytes after the company id in hex, for manufacturer data that is
    /// not decoded.
    let rest: String?
}

/// The text of the expanded device row and of the Advertisement page, from an
/// `Advertisement`. Each value is the bare value, with no line under it.
/// CoreBluetooth gives no address, no address type, no bytes, no PHY, and no
/// PDU type, so this type writes no row for any of them: the platform's
/// identifier takes the place of the address, and the fields CoreBluetooth
/// parsed take the place of the AD structures. The Address type row is left
/// out because the top two bits of an address say its random type only when
/// the platform reports that the address is random.
enum AdvertisementText {
    /// "45 s", "2 min 14 s", or "1 h 3 min". Seconds are rounded down.
    static func duration(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        if whole < 60 {
            return "\(whole) s"
        }
        if whole < 3600 {
            return "\(whole / 60) min \(whole % 60) s"
        }
        return "\(whole / 3600) h \(whole % 3600 / 60) min"
    }

    /// "High", "Low", "High, low", or "None", for the value of
    /// `recognizedBy(low:high:)` and of `slotsPinned(_:)`.
    static func slots(low: Bool, high: Bool) -> String {
        switch (low, high) {
        case (true, true): "High, low"
        case (true, false): "Low"
        case (false, true): "High"
        case (false, false): "None"
        }
    }

    /// The slots whose token verified against one of the app's registrations.
    static func recognizedBy(low: Bool, high: Bool) -> String {
        slots(low: low, high: high)
    }

    /// "1, nRF52840", or the code alone for code 0 and for a code that
    /// `DeviceModels` does not list.
    static func model(_ code: Int) -> String {
        [String(code), DeviceModels.name(code)].compactMap { $0 }.joined(separator: ", ")
    }

    static func slotsPinned(_ state: AdvertisedState) -> String {
        slots(low: state.lowPinned, high: state.highPinned)
    }

    /// "On" when the advertisement carries a local name, which the firmware
    /// sends in registration mode only, and "Off" otherwise.
    static func registrationMode(localName: String?) -> String {
        guard let localName, !localName.isEmpty else { return "Off" }
        return "On"
    }

    /// "-56 dBm (-71 to -49)": the latest reading, then the lowest and the
    /// highest.
    static func rssi(_ rssi: Rssi) -> String {
        "\(rssi.valueDbm) dBm (\(rssi.minDbm) to \(rssi.maxDbm))"
    }

    /// The rows of the selected device's row in the device list. A row is
    /// left out when the advertisement does not say it.
    static func summaryRows(_ advertisement: Advertisement, now: Date) -> [AdvertisementRow] {
        var rows = [
            AdvertisementRow(label: "Identifier", value: advertisement.platformId, isMonospaced: true),
            AdvertisementRow(
                label: "Identifier age", value: duration(now.timeIntervalSince(advertisement.addressSince))),
            AdvertisementRow(
                label: "Recognized by",
                value: recognizedBy(low: advertisement.lowTokenMatches, high: advertisement.highTokenMatches)),
        ]
        if let state = advertisement.state {
            rows.append(AdvertisementRow(label: "Model", value: model(state.model)))
            rows.append(AdvertisementRow(label: "Slots pinned", value: slotsPinned(state)))
        }
        if let fields = advertisement.details?.parsedFields {
            rows.append(AdvertisementRow(label: "Registration mode", value: registrationMode(localName: fields.localName)))
        }
        rows.append(
            AdvertisementRow(label: "Packet", value: advertisement.isConnectable ? "connectable" : "not connectable"))
        if let interval = advertisement.interval {
            rows.append(AdvertisementRow(label: "Interval", value: "\(interval) ms"))
        }
        rows.append(AdvertisementRow(label: "RSSI", value: rssi(advertisement.rssi)))
        return rows
    }

    /// The Reception section of the Advertisement page.
    static func receptionRows(_ advertisement: Advertisement, now: Date, locale: Locale = .current) -> [AdvertisementRow] {
        var rows = [AdvertisementRow(label: "RSSI", value: rssi(advertisement.rssi))]
        if let interval = advertisement.interval {
            rows.append(AdvertisementRow(label: "Interval", value: "\(interval) ms"))
        }
        let count = advertisement.packetCount.formatted(.number.locale(locale))
        rows.append(
            AdvertisementRow(
                label: "Packets", value: "\(count) in \(duration(now.timeIntervalSince(advertisement.firstSeen)))"))
        let ago = max(0, now.timeIntervalSince(advertisement.timestamp))
        rows.append(AdvertisementRow(label: "Last packet", value: String(format: "%.1f s", ago)))
        rows.append(AdvertisementRow(label: "Connectable", value: advertisement.isConnectable ? "Yes" : "No"))
        if let level = advertisement.details?.parsedFields?.txPowerLevel {
            rows.append(AdvertisementRow(label: "TX power", value: "\(level) dBm"))
        }
        return rows
    }

    /// The Identity section of the Advertisement page.
    static func identityRows(_ advertisement: Advertisement, now: Date) -> [AdvertisementRow] {
        [
            AdvertisementRow(label: "Device id", value: advertisement.id, isMonospaced: true),
            AdvertisementRow(
                label: "Recognized by",
                value: recognizedBy(low: advertisement.lowTokenMatches, high: advertisement.highTokenMatches)),
            AdvertisementRow(label: "Identifier", value: advertisement.platformId, isMonospaced: true),
            AdvertisementRow(
                label: "Identifier age", value: duration(now.timeIntervalSince(advertisement.addressSince))),
            AdvertisementRow(label: "Identifiers seen", value: String(advertisement.addressesSeen)),
        ]
    }

    /// The company id as "0xNNNN".
    static func companyId(_ id: UInt16) -> String {
        String(format: "0x%04X", id)
    }

    /// The bytes as two-digit upper-case hex, separated by spaces.
    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// The manufacturer data, decoded when it has the company id
    /// `companyId` and the full length of a BlueConnect advertisement.
    static func manufacturer(
        _ data: Data, advertisement: Advertisement,
        companyId expected: UInt16 = BlueConnectConstants.manufacturerCompanyId
    ) -> ManufacturerText? {
        guard let manufacturer = ManufacturerData(data) else { return nil }
        let tokensLength = 2 * BlueConnectConstants.identityTokenLength
        guard manufacturer.companyId == expected, manufacturer.payload.count == 2 + tokensLength,
            let state = manufacturer.state, state.identityTokens.count == tokensLength
        else {
            return ManufacturerText(
                companyId: companyId(manufacturer.companyId), status: nil, statusLines: [], formatVersion: nil,
                tokens: [], rest: hex(manufacturer.payload))
        }
        let lines = [
            ManufacturerText.StatusLine(bits: "Bits 7–5", text: "Model " + model(state.model)),
            ManufacturerText.StatusLine(bits: "Bits 4–2", text: "Reserved, \(state.reserved)"),
            ManufacturerText.StatusLine(bits: "Bit 1", text: "High \(state.highPinned ? "pinned" : "empty")"),
            ManufacturerText.StatusLine(bits: "Bit 0", text: "Low \(state.lowPinned ? "pinned" : "empty")"),
        ]
        let tokens = [
            token(slot: 0, tokens: state.identityTokens, matches: advertisement.lowTokenMatches),
            token(slot: 1, tokens: state.identityTokens, matches: advertisement.highTokenMatches),
        ]
        return ManufacturerText(
            companyId: companyId(manufacturer.companyId), status: state.status, statusLines: lines,
            formatVersion: state.formatVersion.map { String($0) }, tokens: tokens, rest: nil)
    }

    private static func token(slot: Int, tokens: Data, matches: Bool) -> ManufacturerText.Token {
        let bytes = [UInt8](tokens)
        let start = slot * BlueConnectConstants.identityTokenLength
        let nonceEnd = start + BlueConnectConstants.identityTokenNonceLength
        let end = start + BlueConnectConstants.identityTokenLength
        return ManufacturerText.Token(
            title: slot == 0 ? "Low-slot token" : "High-slot token", nonce: hex(Data(bytes[start..<nonceEnd])),
            tag: hex(Data(bytes[nonceEnd..<end])), verdict: matches ? "Match" : "No match", matches: matches)
    }
}
