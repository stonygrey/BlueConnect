// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import SwiftUI

/// The background of a card's rows: the list's row colour with a 4-point bar on
/// the leading edge. The list clips a section's rows to its rounded shape, so
/// the bars join into one.
private struct PrivilegeBar: View {
    let permitted: Bool

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(permitted ? Color(red: 0, green: 20 / 255, blue: 168 / 255) : Color(red: 198 / 255, green: 40 / 255, blue: 40 / 255))
                .frame(width: 4)
            Color(uiColor: .secondarySystemGroupedBackground)
        }
    }
}

/// The Low and High tabs: the serial number and Echo cards. The device
/// enforces the tier, so on Low the serial number commands come back
/// `PERMISSION_DENIED`. A card's bar is blue when this tab's tier may run its
/// commands and red when the device will refuse them.
struct CommandsView: View {
    @Environment(AppModel.self) private var model
    let tier: Tier
    @State private var serialInput = String(Int.random(in: 1...65535))
    @State private var echoInput = "Hello, Verdigris!"

    var body: some View {
        List {
            Section {
                DeviceHeader()
                Text(tier.title)
                    .font(.title3)
            }
            Section("Serial Number") {
                TextField("Serial number", text: $serialInput)
                    .accessibilityIdentifier("serial-input-\(tier.rawValue)")
                HStack {
                    Button("Read") { Task { await readSerial() } }
                        .accessibilityIdentifier("serial-read-\(tier.rawValue)")
                    Button("Write") { Task { await writeSerial() } }
                        .accessibilityIdentifier("serial-write-\(tier.rawValue)")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canRun)
            }
            .listRowBackground(PrivilegeBar(permitted: tier == .high))
            // The LED card is switched off for now. The LED commands and their
            // state in the models are kept.
            // Section("LED 1") {
            //     HStack(spacing: 16) {
            //         Button {
            //             Task { await model.commands.tapLed(tier: tier) }
            //         } label: {
            //             ZStack {
            //                 Circle()
            //                     .fill(ledColor)
            //                     .frame(width: 44, height: 44)
            //                 if model.commands.ledOn[tier] == nil {
            //                     Image(systemName: "arrow.clockwise")
            //                         .foregroundStyle(.white)
            //                 }
            //             }
            //         }
            //         .buttonStyle(.plain)
            //         .accessibilityIdentifier("led-\(tier.rawValue)")
            //         .accessibilityLabel(ledLabel)
            //         .disabled(!model.canRun)
            //         Text(ledLabel)
            //             .font(.footnote)
            //             .accessibilityIdentifier("led-label-\(tier.rawValue)")
            //         Spacer()
            //         Button {
            //             Task { await model.commands.readLed(tier: tier) }
            //         } label: {
            //             Image(systemName: "arrow.clockwise")
            //         }
            //         .accessibilityIdentifier("led-read-\(tier.rawValue)")
            //         .help("Read LED state")
            //         .disabled(!model.canRun)
            //     }
            // }
            Section("Echo") {
                TextField("Payload", text: $echoInput)
                    .accessibilityIdentifier("echo-input-\(tier.rawValue)")
                Button("Write") { Task { await echo() } }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("echo-write-\(tier.rawValue)")
                    .disabled(!model.canRun)
            }
            .listRowBackground(PrivilegeBar(permitted: true))
        }
    }

    private var ledColor: Color {
        switch model.commands.ledOn[tier] {
        case .some(true): .yellow
        case .some(false): .gray
        case .none: .secondary
        }
    }

    private var ledLabel: String {
        switch model.commands.ledOn[tier] {
        case .some(true): "LED 1 is on. Tap to switch it off"
        case .some(false): "LED 1 is off. Tap to switch it on"
        case .none: "LED 1 state not read yet. Tap to read it"
        }
    }

    private func readSerial() async {
        if let name = await model.commands.run(tier: tier, { try await $0.getSerialNumber() }) {
            model.toasts.info("Advertising as '\(name)'")
        }
    }

    private func writeSerial() async {
        guard let serial = UInt16(serialInput.trimmingCharacters(in: .whitespaces)), serial != 0 else {
            model.toasts.error("Serial number must be a whole number from 1 to 65535.")
            return
        }
        if let name = await model.commands.run(tier: tier, { try await $0.setSerialNumber(serial) }) {
            model.toasts.info("Now advertising as '\(name)'")
            serialInput = String(Int.random(in: 1...65535))
        }
    }

    private func echo() async {
        let payload = Data(echoInput.utf8)
        if let reply = await model.commands.run(tier: tier, { try await $0.echo(payload) }) {
            let text = String(decoding: reply, as: UTF8.self)
            if !text.isEmpty {
                model.toasts.info(text)
            }
        }
    }
}
