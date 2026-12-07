// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// A group of MCUmgr commands, as the MCUmgr page lists it.
struct McuMgrCommandGroup: Identifiable {
    let name: String
    let commands: [McuMgrCommand]

    var id: String { name }
}

/// The MCUmgr page and the page of one MCUmgr command. Each command opens its
/// own high privilege session and closes it when the device has answered. The
/// command gate of `CommandRunner` is held meanwhile, so nothing else is sent
/// to the device.
@MainActor
@Observable
final class McuMgrRunner {
    private let sessions: McuMgrSessions
    private let commands: CommandRunner
    private let selectedDevice: SelectedDevice
    private let updater: FirmwareUpdater
    private let toasts: Toasts

    /// The groups to list: the app's commands in the groups the device serves.
    private(set) var groups: [McuMgrCommandGroup] = McuMgrRunner.groups(served: nil)
    private(set) var isReadingGroups = false
    /// The command whose page is open.
    private(set) var command: McuMgrCommand?
    /// What the user typed for each parameter of `command`, by parameter name.
    var inputs: [String: String] = [:]
    private(set) var isRunning = false
    /// The line under the Run button: the command's text, or the failure.
    private(set) var status = ""
    private(set) var report: McuMgrReport?

    /// The groups each device served when it was last asked, by device id. A
    /// device with no enumeration group has no entry, and all the app's
    /// groups are listed for it.
    private var served: [String: Set<Int>] = [:]
    /// The updater's count of finished updates when `served` was last filled.
    /// New firmware may serve other groups, so a finished update empties it.
    private var servedAtUpdate = 0

    init(
        sessions: McuMgrSessions, commands: CommandRunner, selectedDevice: SelectedDevice, updater: FirmwareUpdater,
        toasts: Toasts
    ) {
        self.toasts = toasts
        self.sessions = sessions
        self.commands = commands
        self.selectedDevice = selectedDevice
        self.updater = updater
    }

    /// Called when the MCUmgr page opens. The device is asked once for the
    /// groups it serves.
    func readGroups() async {
        if servedAtUpdate != updater.finishedUpdates {
            served.removeAll()
            servedAtUpdate = updater.finishedUpdates
        }
        let known = selectedDevice.id.flatMap { served[$0] }
        groups = Self.groups(served: known)
        guard known == nil, let id = selectedDevice.id, selectedDevice.registered?.high != nil else { return }
        isReadingGroups = true
        defer { isReadingGroups = false }
        await commands.exclusive { [self] in
            let transport = sessions.transport()
            defer { transport.close() }
            // A failure leaves every group listed.
            guard let list = try? await McuMgrCommands.servedGroups(transport) else { return }
            served[id] = Set(list)
            groups = Self.groups(served: Set(list))
        }
    }

    func open(id: String) {
        guard command?.id != id else { return }
        command = McuMgrCommands.all.first { $0.id == id }
        inputs = [:]
        status = ""
        report = nil
    }

    func run() async {
        guard let command else { return }
        var arguments: [String: String] = [:]
        for parameter in command.parameters {
            let typed = (inputs[parameter.name] ?? "").trimmingCharacters(in: .whitespaces)
            if !typed.isEmpty {
                arguments[parameter.name] = typed
            } else if !parameter.optional {
                status = "Enter the \(parameter.name)."
                report = nil
                return
            }
        }
        await commands.exclusive { [self] in
            isRunning = true
            status = ""
            report = nil
            defer { isRunning = false }
            let transport = sessions.transport()
            defer { transport.close() }
            do {
                let result = try await command.run(transport, arguments)
                status = result.text ?? ""
                report = result
            } catch {
                appLogger.warning("MCUmgr \(command.id, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                // The page keeps the failure as its status. It is also shown
                // as a toast, as every failure of the device is.
                status = McuMgrCommands.describeFailure(error)
                toasts.error(status)
            }
        }
    }

    private static func groups(served: Set<Int>?) -> [McuMgrCommandGroup] {
        var names: [String] = []
        var byName: [String: [McuMgrCommand]] = [:]
        for command in McuMgrCommands.all where served?.contains(command.groupId) ?? true {
            if byName[command.group] == nil {
                names.append(command.group)
            }
            byName[command.group, default: []].append(command)
        }
        return names.map { McuMgrCommandGroup(name: $0, commands: byName[$0] ?? []) }
    }
}
