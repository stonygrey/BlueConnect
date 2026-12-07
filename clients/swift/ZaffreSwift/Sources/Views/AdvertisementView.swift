// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import SwiftUI

/// The Advertisement page of one device: the Reception, Identity, and
/// Advertised fields sections. It reads the device's entry in
/// `AppModel.devices` every 500 ms, the rate at which the model samples the
/// scanner, so it follows the live advertisement.
///
/// CoreBluetooth gives no bytes, so the page has no Raw view and no Decoded
/// and Raw control. The Advertised fields section is built from the fields
/// CoreBluetooth parsed, which `CoreBluetoothScanner` passes in
/// `PacketDetails.parsedFields`.
struct AdvertisementView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let deviceId: String
    let title: String

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                if let advertisement = model.devices.first(where: { $0.id == deviceId }) {
                    content(advertisement, now: context.date)
                } else {
                    ContentUnavailableView(
                        "Not advertising", systemImage: "antenna.radiowaves.left.and.right.slash",
                        description: Text("The device has not been heard for a minute."))
                }
            }
            .navigationTitle("Advertisement")
            .navigationSubtitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func content(_ advertisement: Advertisement, now: Date) -> some View {
        List {
            Section("Reception") {
                ForEach(AdvertisementText.receptionRows(advertisement, now: now)) { AdvertisementRowView(row: $0) }
            }
            Section("Identity") {
                ForEach(AdvertisementText.identityRows(advertisement, now: now)) { AdvertisementRowView(row: $0) }
            }
            if let fields = advertisement.details?.parsedFields {
                Section("Advertised fields") {
                    ParsedFieldCards(fields: fields, advertisement: advertisement)
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

/// One card for each field CoreBluetooth reported: manufacturer data, service
/// UUIDs, local name, and TX power level.
private struct ParsedFieldCards: View {
    let fields: ParsedAdvertisementFields
    let advertisement: Advertisement

    var body: some View {
        if let data = fields.manufacturerData,
            let text = AdvertisementText.manufacturer(data, advertisement: advertisement)
        {
            FieldCard(title: "Manufacturer data") {
                ManufacturerCard(text: text)
            }
        }
        if !fields.serviceUuids.isEmpty {
            FieldCard(title: "Service UUIDs") {
                ForEach(fields.serviceUuids, id: \.self) { uuid in
                    Text(uuid)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        if let name = fields.localName {
            FieldCard(title: "Local name") {
                Text(name)
                    .font(.callout.monospaced())
            }
        }
        if let level = fields.txPowerLevel {
            FieldCard(title: "TX power level") {
                Text("\(level) dBm")
            }
        }
    }
}

/// A list row with a title above its content.
private struct FieldCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content
        }
        .padding(.vertical, 4)
    }
}

/// The decoded manufacturer data: company id, status bits, format version,
/// and the two tokens.
private struct ManufacturerCard: View {
    let text: ManufacturerText

    var body: some View {
        AdvertisementRowView(row: AdvertisementRow(label: "Company id", value: text.companyId))
        if let rest = text.rest {
            Text(rest)
                .font(.callout.monospaced())
                .textSelection(.enabled)
        }
        if let status = text.status {
            VStack(alignment: .leading, spacing: 6) {
                AdvertisementRowView(row: AdvertisementRow(label: "Status", value: String(format: "0x%02X", status)))
                StatusBits(status: status)
                ForEach(text.statusLines, id: \.bits) { line in
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.bits)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(width: 76, alignment: .leading)
                        Text(line.text)
                            .font(.footnote)
                    }
                }
            }
        }
        if let version = text.formatVersion {
            AdvertisementRowView(row: AdvertisementRow(label: "Format version", value: version))
        }
        ForEach(text.tokens, id: \.title) { token in
            VStack(alignment: .leading, spacing: 4) {
                Text(token.title)
                    .font(.subheadline.weight(.semibold))
                Text("Nonce \(token.nonce)")
                    .font(.footnote.monospaced())
                Text("Tag \(token.tag)")
                    .font(.footnote.monospaced())
                Label {
                    Text(token.verdict)
                } icon: {
                    if token.matches {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                .font(.footnote)
                .foregroundStyle(token.matches ? .primary : .secondary)
            }
        }
    }
}

/// The status byte as eight cells, bit 7 first. The model bits, the reserved
/// bits, and the slot bits each have their own fill.
struct StatusBits: View {
    let status: UInt8

    var body: some View {
        HStack(spacing: 4) {
            ForEach((0..<8).reversed(), id: \.self) { bit in
                let (fill, ink) = Self.colours(bit: bit)
                VStack(spacing: 2) {
                    Text("\(bit)")
                        .font(.caption2)
                    Text("\((status >> bit) & 1)")
                        .font(.callout.monospaced().weight(.semibold))
                }
                .foregroundStyle(Color(rgb: ink))
                .frame(maxWidth: 36)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(Color(rgb: fill), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Status bits %@", String(status, radix: 2).leftPadded(to: 8)))
    }

    /// The fill and the text colour of a bit's cell, as 0xRRGGBB.
    private static func colours(bit: Int) -> (fill: UInt32, ink: UInt32) {
        switch bit {
        case 5...7: (0xF2C14E, 0x141218)
        case 2...4: (0x36343B, 0xCAC4D0)
        default: (0x7FD8C8, 0x141218)
        }
    }
}

/// A label on the left and a value, with an optional line under it, on the
/// right.
struct AdvertisementRowView: View {
    let row: AdvertisementRow
    @ScaledMetric(relativeTo: .body) private var labelWidth = 128

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(row.label)
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
            Text(row.value)
                .font(row.isMonospaced ? .body.monospaced() : .body)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

extension Color {
    /// The colour 0xRRGGBB, the same in the light and the dark theme.
    init(rgb: UInt32) {
        self.init(
            red: Double((rgb >> 16) & 0xff) / 255, green: Double((rgb >> 8) & 0xff) / 255,
            blue: Double(rgb & 0xff) / 255)
    }
}

extension String {
    fileprivate func leftPadded(to length: Int) -> String {
        String(repeating: "0", count: max(0, length - count)) + self
    }
}
