// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import SwiftUI

/// A device's page: the Connect button, one row for each of the device's
/// sections, and the link log. A row shows its section's title and a
/// description of it.
struct DeviceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var model = model
        Group {
            if model.isDeviceOpen, let name = model.selectedDevice.name {
                List(selection: $model.section) {
                    Section {
                        connection
                    }
                    Section {
                        ForEach(AppSection.allCases) { section in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(section.title)
                                    Text(section.summary)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                // In a compact width a row opens a page, so
                                // it has a chevron. In a regular width the
                                // section is in the next column and the row
                                // is marked as selected.
                                if sizeClass == .compact {
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .tag(section)
                            // The two lines are one accessibility element,
                            // which has the row's identifier.
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("section-\(section.rawValue)")
                        }
                    } footer: {
                        if model.selectedDevice.registered?.high == nil {
                            Text("Firmware and MCUmgr need a high privilege registration with the device.")
                        }
                    }
                    LinkLogSection()
                }
                // The list is a column of a NavigationSplitView, whose default
                // style draws the three sections as one run of rows and pins
                // a section's footer to the bottom of the screen. The grouped
                // style draws each section as a card with its footer under it.
                .listStyle(.insetGrouped)
                .navigationTitle(name)
                .toolbar {
                    // The same icons as the device list: an arrow for each
                    // tier the app holds a registration in. They are not buttons,
                    // so they are drawn without the toolbar's button
                    // background.
                    let registered = model.selectedDevice.registered
                    if registered?.high != nil || registered?.low != nil {
                        ToolbarItem(placement: .topBarTrailing) {
                            HStack(spacing: 4) {
                                if registered?.high != nil {
                                    Image(systemName: "arrow.up.circle")
                                        .help("registered: high")
                                        .accessibilityLabel("registered: high")
                                }
                                if registered?.low != nil {
                                    Image(systemName: "arrow.down.circle")
                                        .help("registered: low")
                                        .accessibilityLabel("registered: low")
                                }
                            }
                            .foregroundStyle(.green)
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                }
            } else {
                ContentUnavailableView(
                    "No device is selected", systemImage: "antenna.radiowaves.left.and.right",
                    description: Text("Select one in the device list."))
            }
        }
    }

    /// The Connect or Disconnect button, and a line that says what commands
    /// do in the present state.
    @ViewBuilder private var connection: some View {
        let isOpen = model.deviceSession.peripheral(for: model.selectedDevice.id) != nil
        HStack {
            if isOpen {
                Button("Disconnect") { Task { await model.commands.disconnect() } }
                    .accessibilityIdentifier("disconnect")
                    .disabled(model.commands.isBusy)
            } else {
                Button("Connect") { Task { await model.commands.connect() } }
                    .accessibilityIdentifier("connect")
                    .disabled(!model.canRun || model.selectedDevice.registered == nil)
            }
            Text(connectionText(isOpen: isOpen))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("connection")
            Spacer()
        }
        .buttonStyle(.bordered)
    }

    private func connectionText(isOpen: Bool) -> String {
        if isOpen, let tier = model.deviceSession.tier {
            return "Connected, \(tier.rawValue) privilege. Commands use this session."
        }
        if model.deviceSession.isOpening {
            return "Connecting…"
        }
        return "Not connected. Each command connects for itself."
    }
}
