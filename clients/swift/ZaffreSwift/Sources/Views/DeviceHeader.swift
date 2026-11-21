// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import SwiftUI

/// The device selected on the Devices tab, which this tab's commands go to.
/// The line is empty when no device is selected, and keeps its height so
/// that the rows below it do not move.
struct DeviceHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            Text(model.selectedDevice.name ?? " ")
                .font(.title2)
                .accessibilityIdentifier("selected-name")
            if model.selectedDevice.id != nil {
                let paired = model.selectedDevice.paired != nil
                Text(paired ? "paired" : "selected")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(paired ? Color.green.opacity(0.25) : Color.blue.opacity(0.25), in: Capsule())
                    .accessibilityIdentifier("selected-state")
            }
        }
    }
}
