// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation

/// Makes the transports that carry MCUmgr frames to the selected device.
/// Every frame goes through a high privilege Noise session, because the
/// device runs MCUmgr commands for no other session. A transport uses the
/// session the user opened on the device's page while that session is open.
@MainActor
final class McuMgrSessions {
    private let scanner: any BleScanner
    private let options: SessionOptions
    private let registrations: Registrations
    private let selectedDevice: SelectedDevice
    private let deviceSession: DeviceSession

    init(
        scanner: any BleScanner, options: SessionOptions, registrations: Registrations, selectedDevice: SelectedDevice,
        deviceSession: DeviceSession
    ) {
        self.scanner = scanner
        self.options = options
        self.registrations = registrations
        self.selectedDevice = selectedDevice
        self.deviceSession = deviceSession
    }

    /// A transport that opens its session when the first frame is sent. A
    /// device that is not found is looked for again until `reappear` has
    /// passed. A firmware update gives the time a device takes to exchange
    /// its image slots and advertise again. A single command gives none.
    func transport(reappear: Duration = .zero) -> NoiseMcuMgrTransport {
        NoiseMcuMgrTransport(held: { [self] in try held() }) { [self] in try await open(reappear: reappear) }
    }

    /// The session the user opened with the selected device; nil when there
    /// is none. A low privilege session is an error, because the device
    /// accepts one connection, so the transport cannot open its own.
    private func held() throws -> SecurePeripheral? {
        guard let open = deviceSession.peripheral(for: selectedDevice.id) else { return nil }
        guard deviceSession.tier == .high else {
            throw BlueConnectError.invalidOperation("The open session is low privilege. Disconnect, and MCUmgr opens a high privilege session.")
        }
        return open
    }

    private func open(reappear: Duration) async throws -> SecurePeripheral {
        let id = selectedDevice.id
        guard registrations.registration(id, .high) != nil else {
            throw BlueConnectError.invalidOperation("MCUmgr needs a high privilege registration with the device.")
        }
        let started = ContinuousClock.now
        while true {
            do {
                let device = try await selectedDevice.find()
                let peripheral = try scanner.createPeripheral(device)
                let secure = SecurePeripheral(
                    peripheral: peripheral, options: options.current, security: registrations.security(for: id, tier: .high))
                do {
                    try await peripheral.connect()
                    return secure
                } catch {
                    await secure.close()
                    throw error
                }
            } catch let error as BlueConnectError {
                guard case .transport = error, ContinuousClock.now - started < reappear else {
                    throw error
                }
                try await Task.sleep(for: .seconds(1))
            }
        }
    }
}
