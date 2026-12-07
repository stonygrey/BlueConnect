// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
@preconcurrency import iOSMcuManagerLibrary

/// The transport Nordic's MCUmgr library sends its frames through. Each frame
/// goes to the device in a `McuMgr` command on a high privilege Noise session,
/// and the command's reply is the frame MCUmgr answered with.
///
/// A frame goes through the session `held` returns when there is one, which
/// is the session the user opened on the device's page. Otherwise the session
/// is opened by `open` when a frame is first sent, and again after the device
/// has reset into new firmware. `open` finds the device in
/// the scan list, so a device that has changed its address is still reached.
///
/// The library's own timeout for a frame is not applied. `SecurePeripheral`
/// ends a command that has had no reply after `mcuMgrTimeout`.
@MainActor
final class NoiseMcuMgrTransport: @preconcurrency McuMgrTransport {
    /// The library's limit on the first upload chunk. Later chunks are as
    /// long as the buffer size the device reports, which is
    /// `SecurePeripheral.maxMcuMgrFrame`.
    var mtu: Int! = 1024
    let mode: McuMgrTransportMode = .default

    private let held: @MainActor () throws -> SecurePeripheral?
    private let open: @MainActor () async throws -> SecurePeripheral
    /// The held session whose disconnection is being watched for.
    private var watched: SecurePeripheral?
    private var heldWatcher: Task<Void, Never>?
    private var session: SecurePeripheral?
    private var opening: Task<SecurePeripheral, any Error>?
    private var watcher: Task<Void, Never>?
    private var observers: [any ConnectionObserver] = []

    init(
        held: @escaping @MainActor () throws -> SecurePeripheral?,
        open: @escaping @MainActor () async throws -> SecurePeripheral
    ) {
        self.held = held
        self.open = open
    }

    /// The frame is an SMP header and a CBOR body, as on Nordic's Bluetooth
    /// transport.
    func getScheme() -> McuMgrScheme { .ble }

    /// This transport has one mode.
    func switchMode(to newMode: McuMgrTransportMode, with modeParameter: Any?) throws {}

    func send<T: McuMgrResponse>(data: Data, timeout: Int, autoRetry: Bool, callback: @escaping McuMgrCallback<T>) {
        Task {
            do {
                let reply = try await exchange(data)
                let response: T = try McuMgrResponse.buildResponse(scheme: .ble, data: reply)
                callback(response, nil)
            } catch {
                callback(nil, error)
            }
        }
    }

    private func exchange(_ frame: Data) async throws -> Data {
        // On this error the library sends shorter upload chunks.
        guard frame.count <= SecurePeripheral.maxMcuMgrFrame else {
            throw McuMgrTransportError.insufficientMtu(mtu: 1024)
        }
        if let held = try held() {
            watch(held)
            return try await held.mcuMgr(frame: frame)
        }
        let secure = try await connected()
        do {
            return try await secure.mcuMgr(frame: frame)
        } catch {
            await drop(secure)
            throw error
        }
    }

    /// The open session, or a new one.
    private func connected() async throws -> SecurePeripheral {
        if let session {
            return session
        }
        if let opening {
            return try await opening.value
        }
        let task = Task { try await open() }
        opening = task
        defer { opening = nil }
        let secure = try await task.value
        session = secure
        watcher = Task { [weak self] in
            for await state in secure.peripheral.states() where state == .disconnected {
                await self?.drop(secure)
                return
            }
        }
        notify(.connected)
        return secure
    }

    /// Reports the disconnection of a held session to the library, whose
    /// reset step waits for it. The session is not this transport's to close.
    private func watch(_ held: SecurePeripheral) {
        guard watched !== held else { return }
        watched = held
        heldWatcher?.cancel()
        heldWatcher = Task { [weak self] in
            for await state in held.peripheral.states() where state == .disconnected {
                self?.notify(.disconnected(expected: false))
                return
            }
        }
        notify(.connected)
    }

    /// Closes the session, so that the next frame opens a new one, and reports
    /// the disconnection to the library, whose reset step waits for it.
    private func drop(_ secure: SecurePeripheral) async {
        guard session === secure else { return }
        session = nil
        watcher?.cancel()
        watcher = nil
        await secure.close()
        notify(.disconnected(expected: false))
    }

    private func notify(_ state: McuMgrTransportState) {
        for observer in observers {
            observer.transport(self, didChangeStateTo: state)
        }
    }

    func connect(_ callback: @escaping ConnectionCallback) {
        Task {
            do {
                if let held = try held() {
                    watch(held)
                } else {
                    _ = try await connected()
                }
                callback(.connected)
            } catch {
                callback(.failed(error))
            }
        }
    }

    func close() {
        observers.removeAll()
        heldWatcher?.cancel()
        heldWatcher = nil
        watched = nil
        Task {
            if let session {
                await drop(session)
            }
        }
    }

    func addObserver(_ observer: any ConnectionObserver) {
        observers.append(observer)
    }

    func removeObserver(_ observer: any ConnectionObserver) {
        observers.removeAll { $0 === observer }
    }
}
