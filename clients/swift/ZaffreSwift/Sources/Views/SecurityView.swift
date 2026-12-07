// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import SwiftUI

/// The Security page: the app's registrations with the selected device, one card
/// per tier, High first.
struct SecurityView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                Text("Noise XX link security; each tier is enabled independently.")
                Label("Register: Mutual key pinning, confirmed with the board's button.", systemImage: "link")
                    .font(.footnote)
            }
            Section {
                RegistrationCard(tier: .high)
            }
            Section {
                RegistrationCard(tier: .low)
            }
        }
        .navigationTitle("Security")
    }
}

struct RegistrationCard: View {
    @Environment(AppModel.self) private var model
    let tier: Tier
    @State private var scanning = false

    var body: some View {
        let registration = model.registrations.registration(model.selectedDevice.id, tier)
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("\(tier.title): \(registration?.origin.label ?? "Unsecured")")
                    .font(.headline)
                    .accessibilityIdentifier("title-\(tier.rawValue)")
            } icon: {
                Image(systemName: registration != nil ? "iphone.radiowaves.left.and.right" : "iphone.slash")
                    .foregroundStyle(iconColor(registration))
            }
            Text(status(registration))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("status-\(tier.rawValue)")
            if registration != nil {
                Button("Unregister") {
                    Task { await model.commands.unregister(tier: tier) }
                }
                .accessibilityIdentifier("unregister-\(tier.rawValue)")
                .disabled(!model.canRun)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Button("Register") {
                        Task { await model.commands.register(tier: tier) }
                    }
                    .accessibilityIdentifier("register-\(tier.rawValue)")
                    .disabled(!model.canRun)
                    Text("Confirm with \(DeviceModels.confirmButton(tier))")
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
            let result = model.commands.registerResult[tier] ?? ""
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

    private func iconColor(_ registration: TierRegistration?) -> Color {
        guard registration != nil else { return .secondary }
        return model.advertising != nil ? .green : .orange
    }

    /// The scanner lists a device under its device id only when its tokens
    /// match one of the app's registrations. A registered device in the scan list is
    /// therefore one the app can open a session with.
    private func status(_ registration: TierRegistration?) -> String {
        guard registration != nil else {
            return "Not registered (\(tier.rawValue)). Register to run this page's commands"
        }
        if model.advertising != nil {
            return "Sessions are encrypted."
        }
        return "Registered (\(tier.rawValue)), but the device is not advertising to this app. It may be out of range, or it may have been reset. Unregister to start over."
    }
}
