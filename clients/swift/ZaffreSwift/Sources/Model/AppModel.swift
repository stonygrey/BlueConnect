// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import BlueConnectCoreBluetooth
import Foundation
import SwiftUI
import os

let appLogger = Logger(subsystem: "com.stonygrey.zaffre.swift", category: "app")

/// A section of a device, in the order the device's page lists them. Each
/// section has its own page.
enum AppSection: String, Hashable, CaseIterable, Identifiable {
    case security, commands, firmware, mcumgr, soak

    var id: String { rawValue }

    var title: String {
        switch self {
        case .security: "Security"
        case .commands: "Commands"
        case .firmware: "Firmware"
        case .mcumgr: "MCUmgr"
        case .soak: "Soak test"
        }
    }

    /// The line under the title in the section's row of the device page.
    var summary: String {
        switch self {
        case .security: "Register or provision each privilege tier."
        case .commands: "Run the temperature and advertising interval commands at either tier."
        case .firmware: "Update the device's firmware."
        case .mcumgr: "Run MCUmgr commands on the device."
        case .soak: "Connect, send an MCUmgr echo, and disconnect, repeatedly."
        }
    }
}

/// The root model: the scanner, the device list sampled from it every 500 ms,
/// the signal strength history of that list and the colours of its lines,
/// the open pages, and the objects that hold the registrations, the selected
/// device, commands, the soak loop, the firmware updater, MCUmgr, the link
/// log, and toasts.
@MainActor
@Observable
final class AppModel {
    let options = SessionOptions()
    let scanner: CoreBluetoothScanner
    let toasts = Toasts()
    let registrations: Registrations
    let selectedDevice: SelectedDevice
    let deviceSession: DeviceSession
    let commands: CommandRunner
    let loop: SoakLoop
    let updater: FirmwareUpdater
    let mcuMgr: McuMgrRunner
    let linkLog: LinkLog

    /// Devices seen within the expiry window. Devices that advertise a
    /// serial number come first, by name, and the rest follow by id.
    private(set) var devices: [Advertisement] = []
    /// True when the selected device's page is open. A narrow window shows
    /// the device list when it is false.
    var isDeviceOpen: Bool
    /// The section whose page is open; nil when none is.
    var section: AppSection?
    /// The column a narrow window shows when the app starts.
    var compactColumn: NavigationSplitViewColumn
    private(set) var scanFailure: String?
    /// The signal strength of each device in `devices` over the last minute.
    /// `sample` adds one reading a second for each device.
    private(set) var rssiHistory = RssiHistory()
    /// The devices whose line in the signal strength graph has a colour. The
    /// colours are not stored, so every line is grey when the app starts.
    private(set) var rssiColours = RssiColours()
    private var sampling: Task<Void, Never>?

    init() {
        // Made before the objects that create sessions, so that the first
        // session has the log's setting of `logPlaintext`.
        linkLog = LinkLog(options: options)
        scanner = CoreBluetoothScanner(options: options.current)
        registrations = Registrations(store: CredentialStores.platformDefault(), scanner: scanner)
        selectedDevice = SelectedDevice(scanner: scanner, registrations: registrations)
        deviceSession = DeviceSession(
            scanner: scanner, options: options, registrations: registrations, selectedDevice: selectedDevice)
        commands = CommandRunner(
            scanner: scanner, options: options, registrations: registrations, selectedDevice: selectedDevice,
            deviceSession: deviceSession, toasts: toasts)
        loop = SoakLoop(
            scanner: scanner, options: options, registrations: registrations, selectedDevice: selectedDevice,
            deviceSession: deviceSession, toasts: toasts)
        let sessions = McuMgrSessions(
            scanner: scanner, options: options, registrations: registrations, selectedDevice: selectedDevice,
            deviceSession: deviceSession)
        updater = FirmwareUpdater(sessions: sessions, commands: commands, toasts: toasts)
        mcuMgr = McuMgrRunner(
            sessions: sessions, commands: commands, selectedDevice: selectedDevice, updater: updater, toasts: toasts)
        // The app opens on the page of the registered device it last worked
        // with. With no such device it opens on the device list.
        let restored = selectedDevice.registered != nil
        isDeviceOpen = restored
        compactColumn = restored ? .content : .sidebar
        // A session that ends because the device disconnected is reported,
        // as a failed command is. The device restarts during a firmware
        // update, and the update card reports that, so no toast is shown then.
        deviceSession.lost = { [toasts, updater] in
            if !updater.isRunning {
                toasts.error("The connection to the device was lost.")
            }
        }
    }

    /// The selected device's entry in the scan list; nil when no device is
    /// selected or the selected device is not advertising.
    var advertising: Advertisement? {
        devices.first { $0.id == selectedDevice.id }
    }

    /// Commands and registration are allowed when a device is selected, nothing
    /// else is running, and the loop is stopped.
    var canRun: Bool {
        selectedDevice.id != nil && !commands.isBusy && !loop.isRunning
    }

    func start() {
        guard sampling == nil else { return }
        sampling = Task { [scanner] in
            do {
                try await scanner.start()
            } catch {
                scanFailure = describe(error)
                return
            }
            while !Task.isCancelled {
                sample()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Selects a device in the list and opens its page.
    func open(deviceId: String) {
        guard let device = devices.first(where: { $0.id == deviceId }) else { return }
        selectedDevice.select(id: device.id, name: device.localName)
        isDeviceOpen = true
    }

    /// Gives the device's line in the signal strength graph a colour, or
    /// makes it grey again.
    func toggleColour(deviceId: String) {
        rssiColours.toggle(deviceId)
    }

    private func sample() {
        let anonymous = BlueConnectConstants.anonymousDeviceName
        devices = scanner.peripherals.sorted { a, b in
            let aNamed = a.localName != anonymous
            let bNamed = b.localName != anonymous
            if aNamed != bNamed {
                return aNamed
            }
            return aNamed ? (a.localName, a.id) < (b.localName, b.id) : a.id < b.id
        }
        selectedDevice.refreshModel()
        // `record` changes the history once a second. The copy is assigned
        // only then, so the graph is drawn once a second and not at every
        // call of `sample`.
        var history = rssiHistory
        if history.record(now: Date(), heard: devices.map { (id: $0.id, dbm: $0.rssi.valueDbm, at: $0.timestamp) }) {
            rssiHistory = history
        }
    }
}

/// The toast text for `error`: the library's own message for its errors,
/// the device's status for a rejected request.
func describe(_ error: any Error) -> String {
    switch error {
    case let error as BlueConnectError: error.description
    case let error as CommandError: error.description
    case is CancellationError: "Cancelled."
    default: String(describing: error)
    }
}
