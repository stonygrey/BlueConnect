// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import SwiftUI
import UniformTypeIdentifiers

/// The firmware update section of the Firmware page: the version the device runs,
/// the image file to send, and the update's progress. The device accepts an
/// update only on a high privilege session, so the buttons need a high
/// registration.
struct UpdateSection: View {
    @Environment(AppModel.self) private var model
    @State private var choosing = false

    var body: some View {
        let updater = model.updater
        let registered = model.selectedDevice.registered?.high != nil
        let canRun = model.canRun && registered
        Section("Firmware update") {
            row("Device", updater.deviceVersion ?? "version not read yet", id: "update-device-version")
            row(
                "Image", updater.image.map { "\($0.name), version \($0.version), \($0.data.count) bytes" } ?? "none chosen",
                id: "update-image")
            HStack {
                Button("Read version") {
                    Task { await updater.readVersion() }
                }
                .accessibilityIdentifier("update-read")
                .disabled(!canRun)
                Button("Choose image") {
                    choosing = true
                }
                .accessibilityIdentifier("update-choose")
                .disabled(updater.isRunning)
            }
            .buttonStyle(.bordered)
            HStack {
                Button("Update") {
                    Task { await updater.start() }
                }
                .accessibilityIdentifier("update-start")
                .disabled(!canRun || updater.image == nil)
                Button("Cancel") {
                    updater.cancel()
                }
                .accessibilityIdentifier("update-cancel")
                .disabled(!updater.isRunning)
            }
            .buttonStyle(.bordered)
            if let progress = updater.progress {
                ProgressView(value: progress)
                    .accessibilityIdentifier("update-progress")
            }
            if !updater.status.isEmpty {
                Text(updater.status)
                    .accessibilityIdentifier("update-status")
            }
            if !registered {
                Text("An update needs a high privilege registration with the device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            // A file outside the app's container is readable only inside
            // this pair of calls.
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                updater.choose(name: url.lastPathComponent, data: try Data(contentsOf: url))
            } catch {
                model.toasts.error(describe(error))
            }
        }
    }

    private func row(_ label: String, _ value: String, id: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier(id)
        }
    }
}
