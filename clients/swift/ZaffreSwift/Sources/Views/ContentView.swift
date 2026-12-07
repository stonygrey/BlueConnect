// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import SwiftUI

/// The app's three columns: the device list, the selected device's sections,
/// and the open section's page. A wide window shows them side by side. A
/// narrow one shows one at a time, and each selection opens the next. Toasts
/// overlay everything.
struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(preferredCompactColumn: $model.compactColumn) {
            ScanView()
        } content: {
            DeviceView()
        } detail: {
            // A new stack for each section, so that a command page opened in
            // one section is closed when another is selected.
            NavigationStack {
                SectionView(section: model.section)
            }
            .id(model.section)
        }
        .overlay(alignment: .bottom) {
            ToastOverlay()
        }
    }
}

/// The page of one section.
private struct SectionView: View {
    let section: AppSection?

    var body: some View {
        switch section {
        case .security: SecurityView()
        case .commands: CommandsView()
        case .firmware: FirmwareView()
        case .mcumgr: McuMgrView()
        case .soak: SoakView()
        case nil: ContentUnavailableView("Select a section", systemImage: "sidebar.left")
        }
    }
}
