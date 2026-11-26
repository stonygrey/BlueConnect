// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import SwiftUI

/// The Devices tab: the devices that are advertising, each with its name, id,
/// the tiers in which the device has this app's key pinned, and RSSI. A paired device shows as "Verdigris" unless it is in pairing mode.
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
                    device: device, pairedLow: verifies(device, slot: 0), pairedHigh: verifies(device, slot: 1),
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

    /// True when the device's advertised token for the slot (0 for low, 1 for
    /// high) verifies under this app's token key for that device and slot.
    /// Only a device that has this app's key pinned in the slot can produce
    /// the token. The pairing stored in the app is not consulted, so a slot
    /// that was cleared or taken by another client is not marked.
    private func verifies(_ device: Advertisement, slot: Int) -> Bool {
        model.scanner.identityKeys.contains {
            $0.deviceId == device.id && $0.slot == slot && $0.matches(device.identityTokens)
        }
    }
}

struct DeviceRow: View {
    let device: Advertisement
    let pairedLow: Bool
    let pairedHigh: Bool
    let isSelected: Bool

    /// The marked tiers as text, for VoiceOver and the UI tests.
    private var pairedAs: String? {
        pairedLow && pairedHigh ? "paired: low + high" : pairedLow ? "paired: low" : pairedHigh ? "paired: high" : nil
    }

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
            if pairedHigh {
                Image(systemName: "arrow.up.circle")
                    .foregroundStyle(.green)
                    .help("paired: high")
            }
            if pairedLow {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(.green)
                    .help("paired: low")
            }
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
