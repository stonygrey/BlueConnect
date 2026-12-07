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

/// The Commands page: the Temperature and Advertising interval cards, run
/// under the tier chosen at the top. The device enforces the tier, so on Low
/// the advertising interval commands come back `PERMISSION_DENIED`. A card's
/// bar is blue when the chosen tier may run its commands and red when the
/// device will refuse them.
struct CommandsView: View {
    @Environment(AppModel.self) private var model
    @State private var tier: Tier = .high
    @State private var intervalInput = "100"

    var body: some View {
        List {
            Section {
                Picker("Tier", selection: $tier) {
                    Text(Tier.high.title).tag(Tier.high)
                    Text(Tier.low.title).tag(Tier.low)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("tier")
            }
            Section("Temperature") {
                Button("Read") { Task { await readTemperature() } }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("temperature-read-\(tier.rawValue)")
                    .disabled(!model.canRun)
            }
            .listRowBackground(PrivilegeBar(permitted: true))
            Section("Advertising interval") {
                TextField("Milliseconds", text: $intervalInput)
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier("interval-input-\(tier.rawValue)")
                HStack {
                    Button("Read") { Task { await readInterval() } }
                        .accessibilityIdentifier("interval-read-\(tier.rawValue)")
                    Button("Write") { Task { await writeInterval() } }
                        .accessibilityIdentifier("interval-write-\(tier.rawValue)")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canRun)
            }
            .listRowBackground(PrivilegeBar(permitted: tier == .high))
        }
        .navigationTitle("Commands")
        // The page opens on the high tier, unless the app is registered with the
        // device in the low tier only.
        .onAppear {
            let registered = model.selectedDevice.registered
            tier = registered?.low != nil && registered?.high == nil ? .low : .high
        }
    }

    private func readTemperature() async {
        if let celsius = await model.commands.run(tier: tier, { try await $0.getTemperature() }) {
            // The sensor's step is 0.25 °C, which two decimal places show.
            model.toasts.info("Temperature \(celsius.formatted(.number.precision(.fractionLength(2)))) °C")
        }
    }

    private func readInterval() async {
        if let interval = await model.commands.run(tier: tier, { try await $0.getAdvertisingInterval() }) {
            intervalInput = String(interval)
            model.toasts.info("Advertising interval \(interval) ms")
        }
    }

    /// The device holds the limits and refuses a value outside them. Only
    /// text that is not a whole number is refused here, because it cannot be
    /// sent.
    private func writeInterval() async {
        guard let milliseconds = UInt32(intervalInput.trimmingCharacters(in: .whitespaces)) else {
            model.toasts.error("The advertising interval must be a whole number of milliseconds.")
            return
        }
        if let interval = await model.commands.run(tier: tier, { try await $0.setAdvertisingInterval(milliseconds) }) {
            intervalInput = String(interval)
            model.toasts.info("Advertising interval is now \(interval) ms")
        }
    }
}
