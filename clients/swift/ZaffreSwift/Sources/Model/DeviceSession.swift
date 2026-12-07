// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation

/// The session the user opened with Connect on the device's page. The app
/// has at most one. While it is open, commands, MCUmgr, and a firmware update
/// use it. With no session open, each of them opens a connection for itself.
///
/// The session is closed when the device disconnects, and when another device
/// or none is selected.
@MainActor
@Observable
final class DeviceSession {
    private let scanner: any BleScanner
    private let options: SessionOptions
    private let registrations: Registrations
    private let selectedDevice: SelectedDevice

    /// The id of the device the session is with; nil when none is open.
    private(set) var deviceId: String?
    /// The tier of the registration the session was opened with.
    private(set) var tier: Tier?
    /// True from the tap on Connect until the session is open or has failed.
    private(set) var isOpening = false
    /// Called when the session ends because the device disconnected, and not
    /// when `close` ends it.
    var lost: (@MainActor () -> Void)?
    private var peripheral: SecurePeripheral?
    private var watcher: Task<Void, Never>?

    init(scanner: any BleScanner, options: SessionOptions, registrations: Registrations, selectedDevice: SelectedDevice) {
        self.scanner = scanner
        self.options = options
        self.registrations = registrations
        self.selectedDevice = selectedDevice
        selectedDevice.changed = { [weak self] in
            Task { await self?.close() }
        }
    }

    var isOpen: Bool { deviceId != nil }

    /// The open session when it is with the device `id`; nil otherwise.
    func peripheral(for id: String?) -> SecurePeripheral? {
        id != nil && id == deviceId ? peripheral : nil
    }

    /// Connects to the selected device and runs the Noise handshake with the
    /// app's registration in `tier`, so that a registration the device does not have
    /// fails here.
    func open(tier: Tier) async throws {
        await close()
        isOpening = true
        defer { isOpening = false }
        let id = selectedDevice.id
        let device = try await selectedDevice.find()
        let secure = SecurePeripheral(
            peripheral: try scanner.createPeripheral(device), options: options.current,
            security: registrations.security(for: id, tier: tier))
        do {
            try await secure.peripheral.connect()
            try await secure.establish()
        } catch {
            await secure.close()
            throw error
        }
        peripheral = secure
        deviceId = id
        self.tier = tier
        watcher = Task { [weak self] in
            for await state in secure.peripheral.states() where state == .disconnected {
                if await self?.release(secure) == true {
                    self?.lost?()
                }
                return
            }
        }
    }

    func close() async {
        if let peripheral {
            await release(peripheral)
        }
    }

    /// Closes `secure` when it is the open session. A session that was
    /// replaced while the call was waiting is left alone. Returns true when
    /// it closed the session.
    @discardableResult
    private func release(_ secure: SecurePeripheral) async -> Bool {
        guard peripheral === secure else { return false }
        peripheral = nil
        deviceId = nil
        tier = nil
        watcher?.cancel()
        watcher = nil
        await secure.close()
        return true
    }
}
