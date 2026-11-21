// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import SwiftUI

/// The Noise tab: the app's pairings with the selected device, one card per
/// tier, High first.
struct NoiseView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                DeviceHeader()
            }
            Section {
                Text("Noise XX link security; each tier is enabled independently.")
                Label("Pair: Mutual key pinning, confirmed with the board's button.", systemImage: "link")
                    .font(.footnote)
            }
            Section {
                PairingCard(tier: .high)
            }
            Section {
                PairingCard(tier: .low)
            }
        }
    }
}

struct PairingCard: View {
    @Environment(AppModel.self) private var model
    let tier: Tier
    @State private var scanning = false

    var body: some View {
        let pairing = model.pairings.pairing(model.selectedDevice.id, tier)
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("\(tier.title): \(pairing?.origin.label ?? "Unsecured")")
                    .font(.headline)
                    .accessibilityIdentifier("title-\(tier.rawValue)")
            } icon: {
                Image(systemName: pairing != nil ? "iphone.radiowaves.left.and.right" : "iphone.slash")
                    .foregroundStyle(iconColor(pairing))
            }
            Text(status(pairing))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("status-\(tier.rawValue)")
            if pairing != nil {
                Button("Unpair") {
                    Task { await model.commands.unpair(tier: tier) }
                }
                .accessibilityIdentifier("unpair-\(tier.rawValue)")
                .disabled(!model.canRun)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Button("Pair") {
                        Task { await model.commands.pair(tier: tier) }
                    }
                    .accessibilityIdentifier("pair-\(tier.rawValue)")
                    .disabled(!model.canRun)
                    Text("Confirm with \(tier.button)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Button("Scan QR", systemImage: "qrcode.viewfinder") {
                        scanning = true
                    }
                    .accessibilityIdentifier("scan-\(tier.rawValue)")
                    .disabled(model.commands.isBusy || model.loop.isRunning)
                    Text("Provision from the QR created over USB, or an enrollment card.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            let result = model.commands.pairResult[tier] ?? ""
            if !result.isEmpty {
                Text(result)
                    .font(.caption)
                    .accessibilityIdentifier("result-\(tier.rawValue)")
            }
        }
        .padding(.vertical, 4)
        // A List row that holds several buttons triggers them all on a click
        // anywhere in the row unless the buttons are borderless.
        .buttonStyle(.borderless)
        .sheet(isPresented: $scanning) {
            QrScannerSheet { text in
                scanning = false
                Task { await model.commands.provision(tier: tier, text: text) }
            }
        }
    }

    private func iconColor(_ pairing: TierPairing?) -> Color {
        guard pairing != nil else { return .secondary }
        return model.advertising != nil ? .green : .orange
    }

    /// The scanner lists a device under its device id only when its tokens
    /// match one of the app's pairings. A paired device in the scan list is
    /// therefore one the app can open a session with.
    private func status(_ pairing: TierPairing?) -> String {
        guard pairing != nil else {
            return "Not paired (\(tier.rawValue)). Pair to run this page's commands"
        }
        if model.advertising != nil {
            return "Sessions are encrypted."
        }
        return "Paired (\(tier.rawValue)), but the device is not advertising to this app. It may be out of range, or it may have been reset. Unpair to start over."
    }
}
