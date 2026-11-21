// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import SwiftUI

/// The Devices tab: the devices that are advertising, each with its name, id,
/// the tiers the app is paired in, a padlock for an advertised pairing, and
/// RSSI. A paired device shows as "Verdigris" unless it is in pairing mode.
/// Tapping a row selects the device and opens the Noise tab.
struct ScanView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(model.devices) { device in
            Button {
                model.selectedDevice.select(id: device.id, name: device.localName)
                model.tab = .noise
            } label: {
                DeviceRow(
                    device: device, pairedAs: pairedAs(model.pairings.device(device.id)),
                    isSelected: device.id == model.selectedDevice.id)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("device-row")
        }
        .overlay {
            if model.devices.isEmpty {
                ContentUnavailableView {
                    if let failure = model.scanFailure {
                        Label(failure, systemImage: "antenna.radiowaves.left.and.right.slash")
                    } else {
                        ProgressView()
                        Text("Scanning for Verdigris devices…")
                    }
                }
            }
        }
        .overlay(alignment: .bottomLeading) {
            Text(BuildInfo.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .padding(.bottom, 6)
                .allowsHitTesting(false)
                .accessibilityIdentifier("build-label")
        }
    }

    /// The tiers the app is paired with the device in, as a label; nil when
    /// it is not paired.
    private func pairedAs(_ device: PairedDevice?) -> String? {
        guard let device else { return nil }
        return device.low != nil && device.high != nil ? "paired: low + high" : device.low != nil ? "paired: low" : "paired: high"
    }
}

struct DeviceRow: View {
    let device: Advertisement
    let pairedAs: String?
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading) {
                Text(device.localName)
                    .font(.headline)
                Text(device.id)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let pairedAs {
                Text(pairedAs)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.25), in: Capsule())
            }
            Image(systemName: device.isSecured ? "lock.fill" : "lock.open")
                .foregroundStyle(device.isSecured ? .green : .secondary)
                .help(device.isSecured ? "Paired. Only the pinned client is accepted" : "Not paired. Any client can open an encrypted session")
            if !device.isConnectable {
                Text("not connectable")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text("\(device.rssi.valueDbm) dBm")
                .font(.caption)
                .monospacedDigit()
            if isSelected {
                Image(systemName: "checkmark")
                    .foregroundStyle(.tint)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel([device.localName, device.id, pairedAs].compactMap { $0 }.joined(separator: ", "))
    }
}
