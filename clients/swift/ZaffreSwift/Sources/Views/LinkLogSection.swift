// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import SwiftUI

/// The link log section of a device's page: the switch and the size of
/// `LinkLog`, how much it holds, and the Export and Clear buttons. The log
/// holds the traffic of every device, so the section is the same whichever
/// device is selected.
struct LinkLogSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let log = model.linkLog
        Section {
            Toggle("Link log", isOn: Binding(get: { log.isEnabled }, set: { log.setEnabled($0) }))
                .accessibilityIdentifier("link-log-enabled")
            Text(LinkLog.usage(used: log.used, capacity: log.capacity, lines: log.lineCount))
                .monospacedDigit()
                .accessibilityIdentifier("link-log-usage")
            Picker("Size", selection: Binding(get: { log.capacity }, set: { log.setCapacity($0) })) {
                ForEach(LinkLog.Capacity.allCases) { capacity in
                    Text(capacity.title).tag(capacity)
                }
            }
            .accessibilityIdentifier("link-log-size")
            HStack {
                ShareLink("Export", item: LinkLogFile(log: log), preview: SharePreview("Link log"))
                    .accessibilityIdentifier("link-log-export")
                    .disabled(log.lineCount == 0)
                Button("Clear") {
                    log.clear()
                }
                .accessibilityIdentifier("link-log-clear")
                .disabled(log.lineCount == 0)
            }
            .buttonStyle(.bordered)
        } footer: {
            Text("Keeps the most recent traffic of every device, with requests and responses decrypted.")
        }
    }
}
