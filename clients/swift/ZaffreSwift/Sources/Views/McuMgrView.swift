// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import SwiftUI

/// The MCUmgr page: the commands, under a heading for each group. A tap on a
/// command opens its page. The device is asked which groups it serves when
/// the page opens, and the groups it does not serve are left out.
struct McuMgrView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let runner = model.mcuMgr
        List {
            if model.selectedDevice.registered?.high == nil {
                Text("MCUmgr needs a high privilege registration with the device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if runner.isReadingGroups {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Reading the groups the device serves…")
                }
            }
            ForEach(runner.groups) { group in
                Section(group.name) {
                    ForEach(group.commands) { command in
                        NavigationLink(value: McuMgrRoute(id: command.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(command.name)
                                    .font(.headline)
                                Text(command.description)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("command-\(command.group)-\(command.name)")
                    }
                }
            }
        }
        .navigationTitle("MCUmgr")
        .navigationDestination(for: McuMgrRoute.self) { route in
            McuMgrCommandView(id: route.id)
        }
        .task(id: model.selectedDevice.id) {
            await runner.readGroups()
        }
    }
}

/// The page of one MCUmgr command, by the command's id.
struct McuMgrRoute: Hashable {
    let id: String
}

/// One MCUmgr command: a field for each parameter, the Run button, and what
/// the device returned.
struct McuMgrCommandView: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        let runner = model.mcuMgr
        let registered = model.selectedDevice.registered?.high != nil
        List {
            if let command = runner.command, command.id == id {
                Section {
                    Text(command.description)
                    ForEach(command.parameters, id: \.name) { parameter in
                        VStack(alignment: .leading, spacing: 4) {
                            TextField(parameter.optional ? "\(parameter.name) (optional)" : parameter.name, text: input(parameter.name))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("input-\(parameter.name)")
                            Text(parameter.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 12) {
                        Button("Run") {
                            Task { await runner.run() }
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("run")
                        .disabled(!model.canRun || !registered)
                        if runner.isRunning {
                            ProgressView()
                        }
                    }
                } footer: {
                    if !registered {
                        Text("MCUmgr needs a high privilege registration with the device.")
                    }
                }
                if !runner.status.isEmpty {
                    Section {
                        Text(runner.status)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .accessibilityIdentifier("status")
                    }
                }
                if let columns = runner.report?.columns {
                    Section {
                        ReportTable(columns: columns, rows: runner.report?.rows ?? [])
                    }
                }
            }
        }
        .navigationTitle(id)
        .onAppear { runner.open(id: id) }
    }

    private func input(_ name: String) -> Binding<String> {
        let runner = model.mcuMgr
        return Binding(get: { runner.inputs[name] ?? "" }, set: { runner.inputs[name] = $0 })
    }
}

/// A report's table. It scrolls sideways when it is wider than the page.
private struct ReportTable: View {
    let columns: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    ForEach(columns, id: \.self) { column in
                        Text(column)
                            .fontWeight(.semibold)
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(cell)
                        }
                    }
                }
            }
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .padding(.vertical, 4)
        }
        .accessibilityIdentifier("table")
    }
}
