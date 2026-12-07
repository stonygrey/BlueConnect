// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import SwiftUI

/// The device list: the devices that are advertising, each with its name, id,
/// the tiers in which the device has this app's key pinned, and RSSI. A registered
/// device shows as the bare device name unless it is in registration mode. Selecting a row
/// selects the device and opens its page. The chevron button at the end of a
/// row expands the row with what its advertisement says. Selection and
/// expansion are separate: any number of rows can be expanded, and expanding
/// a row does not select its device. While the list has a device,
/// `SignalCard` is above it.
struct ScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The device whose Advertisement page is shown; nil when none is.
    @State private var fieldsOf: FieldsTarget?
    /// The ids of the devices whose rows are expanded. The scanner keeps a
    /// recognized device under one id when its address changes, so its row
    /// stays expanded.
    @State private var expanded: Set<String> = []

    private struct FieldsTarget: Identifiable {
        let id: String
        let title: String
    }

    /// True when the card stays in view while the list scrolls, so that the
    /// line of a device far down the list can be seen when its marker is
    /// tapped. A phone held sideways is about 400 points high, which the
    /// pinned card would fill, so there the card is the first row of the
    /// list and scrolls with it.
    private var isCardPinned: Bool { verticalSizeClass != .compact }

    var body: some View {
        List(selection: opened) {
            if !model.devices.isEmpty && !isCardPinned {
                SignalCard()
                    .selectionDisabled()
            }
            ForEach(model.devices) { device in
                DeviceRow(
                    device: device, recordedName: model.registrations.device(device.id)?.name,
                    registeredLow: verifies(device, slot: 0), registeredHigh: verifies(device, slot: 1),
                    colourSlot: model.rssiColours.slot(of: device.id),
                    toggleColour: { model.toggleColour(deviceId: device.id) },
                    isSelected: device.id == model.selectedDevice.id,
                    isExpanded: Binding(
                        get: { expanded.contains(device.id) },
                        set: { if $0 { expanded.insert(device.id) } else { expanded.remove(device.id) } }),
                    showFields: { fieldsOf = FieldsTarget(id: device.id, title: $0) })
            }
        }
        .sheet(item: $fieldsOf) { target in
            AdvertisementView(deviceId: target.id, title: target.title)
        }
        // The card is as wide as the rows, so a row that scrolls under it
        // is not seen at its sides. The inset has no background of its own:
        // one that reaches the top of the screen is drawn over the page's
        // large title.
        .safeAreaInset(edge: .top, spacing: 0) {
            if !model.devices.isEmpty && isCardPinned {
                SignalCard()
                    .padding(12)
                    .background(SignalPalette.surface, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .navigationTitle("Devices")
        .overlay {
            if model.devices.isEmpty {
                ContentUnavailableView {
                    if let failure = model.scanFailure {
                        Label(failure, systemImage: "antenna.radiowaves.left.and.right.slash")
                    } else {
                        ProgressView()
                        Text("Scanning for \(ProductConstants.deviceName) devices…")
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

    /// The row of the device whose page is open. A narrow window sets it to
    /// nil when it goes back to this list.
    private var opened: Binding<String?> {
        Binding(
            get: { model.isDeviceOpen ? model.selectedDevice.id : nil },
            set: { id in
                if let id {
                    model.open(deviceId: id)
                } else {
                    model.isDeviceOpen = false
                }
            })
    }

    /// True when the device's advertised token for the slot (0 for low, 1 for
    /// high) verifies under this app's token key for that device and slot.
    /// Only a device that has this app's key pinned in the slot can produce
    /// the token. The registration stored in the app is not consulted, so a slot
    /// that was cleared or taken by another client is not marked.
    private func verifies(_ device: Advertisement, slot: Int) -> Bool {
        model.scanner.identityKeys.contains {
            $0.deviceId == device.id && $0.slot == slot && $0.matches(device.identityTokens)
        }
    }
}

struct DeviceRow: View {
    let device: Advertisement
    /// The name in the app's record of the device; nil when it has none.
    let recordedName: String?
    let registeredLow: Bool
    let registeredHigh: Bool
    /// The device's slot of `RssiColours`, or nil when its line in the
    /// signal strength graph is grey.
    let colourSlot: Int?
    let toggleColour: () -> Void
    let isSelected: Bool
    /// True while the row shows the advertisement summary under its header.
    @Binding var isExpanded: Bool
    /// Opens the Advertisement page with the row's title.
    let showFields: (String) -> Void

    /// The marked tiers as text, for VoiceOver and the UI tests.
    private var registeredAs: String? {
        registeredLow && registeredHigh ? "registered: low + high" : registeredLow ? "registered: low" : registeredHigh ? "registered: high" : nil
    }

    private var title: String {
        DeviceModels.title(name: device.localName, model: device.model, recorded: recordedName)
    }

    /// The kit's name, for a row whose title does not have it.
    private var kit: String? {
        title == device.localName ? DeviceModels.name(device.model) : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if isExpanded {
                Divider()
                AdvertisementSummary(device: device, showFields: { showFields(title) })
            }
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            SignalMarker(title: title, slot: colourSlot, toggle: toggleColour)
                // The marker's 44-point target starts 16 points left of the
                // row's content and ends 6 points inside the text. The
                // 13-point marker is then at the left edge of the row's
                // content, and the text is 22 points narrower than in a row
                // without a marker.
                .padding(.leading, -16)
                .padding(.trailing, -6)
            details
            if isSelected {
                Image(systemName: "checkmark")
                    .foregroundStyle(.tint)
                    .padding(.leading, 8)
                    .accessibilityLabel("selected")
            }
            disclosure
        }
    }

    /// The chevron button that expands and collapses the row. A
    /// `DisclosureGroup` is not used, because in a `List` a tap on its label
    /// expands it, and here a tap on the row selects the device. The button
    /// is borderless, so it takes its own taps and does not select the row.
    private var disclosure: some View {
        Button {
            withAnimation { isExpanded.toggle() }
        } label: {
            Image(systemName: "chevron.down")
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .padding(.trailing, -10)
        .accessibilityLabel("Show advertisement")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("advertisement-toggle")
    }

    /// Everything in the row after the marker. It is one accessibility
    /// element, which has the row's identifier and label. The marker is an
    /// element of its own.
    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
            HStack(spacing: 6) {
                Text([kit, device.id].compactMap { $0 }.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if registeredHigh {
                    Image(systemName: "arrow.up.circle")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .help("registered: high")
                }
                if registeredLow {
                    Image(systemName: "arrow.down.circle")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .help("registered: low")
                }
                if !device.isConnectable {
                    Text("not connectable")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text("\(device.rssi.valueDbm) dBm")
                    .font(.caption)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel([title, kit, device.id, registeredAs].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("device-row")
    }
}

/// The expanded part of a device's row: what its advertisement says, as label
/// and value rows, then the All fields button. CoreBluetooth gives no bytes,
/// so there is no Raw button.
private struct AdvertisementSummary: View {
    let device: Advertisement
    let showFields: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(AdvertisementText.summaryRows(device, now: Date())) { row in
                    GridRow {
                        Text(row.label)
                            .foregroundStyle(.secondary)
                        Text(row.value)
                            .font(row.isMonospaced ? .footnote.monospaced() : .footnote)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.footnote)
            // A borderless button takes its own taps, so a tap on it does
            // not also select the row.
            Button("All fields", action: showFields)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("all-fields")
        }
        .padding(.leading, 6)
    }
}
