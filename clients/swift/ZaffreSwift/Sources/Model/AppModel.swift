// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import BlueConnectCoreBluetooth
import Foundation
import os

let appLogger = Logger(subsystem: "com.stonygrey.zaffre.swift", category: "app")

/// The five tabs, in the order they are shown.
enum AppTab: Hashable {
    case devices, noise, high, low, tools
}

/// The root model: the scanner, the device list sampled from it every 500 ms,
/// the open tab, and the objects that hold the pairings, the selected device,
/// commands, the soak loop, the firmware updater, and toasts.
@MainActor
@Observable
final class AppModel {
    let options = BlueConnectOptions()
    let scanner: CoreBluetoothScanner
    let toasts = Toasts()
    let pairings: Pairings
    let selectedDevice: SelectedDevice
    let commands: CommandRunner
    let loop: SoakLoop
    let updater: FirmwareUpdater

    /// Devices seen within the expiry window. Devices that advertise a
    /// serial number come first, by name, and the rest follow by id.
    private(set) var devices: [Advertisement] = []
    var tab: AppTab
    private(set) var scanFailure: String?
    private var sampling: Task<Void, Never>?

    init() {
        scanner = CoreBluetoothScanner(options: options)
        pairings = Pairings(store: CredentialStores.platformDefault(), scanner: scanner)
        selectedDevice = SelectedDevice(scanner: scanner, pairings: pairings)
        commands = CommandRunner(
            scanner: scanner, options: options, pairings: pairings, selectedDevice: selectedDevice, toasts: toasts)
        loop = SoakLoop(scanner: scanner, options: options, pairings: pairings, selectedDevice: selectedDevice)
        updater = FirmwareUpdater(
            scanner: scanner, options: options, pairings: pairings, selectedDevice: selectedDevice,
            commands: commands, toasts: toasts)
        // The app opens on the commands of the paired device it last worked
        // with. With no such device it opens on the device list.
        let restored = selectedDevice.paired
        tab = restored?.high != nil ? .high : restored?.low != nil ? .low : .devices
    }

    /// The selected device's entry in the scan list; nil when no device is
    /// selected or the selected device is not advertising.
    var advertising: Advertisement? {
        devices.first { $0.id == selectedDevice.id }
    }

    /// Commands and pairing are allowed when a device is selected, nothing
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
    }
}

/// The toast text for `error`: the library's own message for its errors,
/// the device's status for a rejected request.
func describe(_ error: any Error) -> String {
    switch error {
    case let error as BlueConnectError: error.description
    case let error as VerdigrisError: error.description
    case is CancellationError: "Cancelled."
    default: String(describing: error)
    }
}
