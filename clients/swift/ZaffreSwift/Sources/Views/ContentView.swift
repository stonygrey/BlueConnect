// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import SwiftUI

/// The five tabs: Devices, Noise, High, Low, and Tools. Every tab opens with no
/// device selected, and its buttons are disabled until one is. Toasts overlay
/// everything.
struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab("Devices", systemImage: "antenna.radiowaves.left.and.right", value: AppTab.devices) {
                ScanView()
            }
            Tab("Noise", systemImage: "lock.shield", value: AppTab.noise) {
                NoiseView()
            }
            Tab("High", systemImage: "arrow.up.circle", value: AppTab.high) {
                CommandsView(tier: .high)
            }
            Tab("Low", systemImage: "arrow.down.circle", value: AppTab.low) {
                CommandsView(tier: .low)
            }
            Tab("Tools", systemImage: "wrench.and.screwdriver", value: AppTab.tools) {
                ToolsView()
            }
        }
        .overlay(alignment: .bottom) {
            ToastOverlay()
        }
    }
}
