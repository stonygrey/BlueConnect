// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
@preconcurrency import iOSMcuManagerLibrary

/// The transport Nordic's MCUmgr library sends its frames through. Each frame
/// goes to the device in a `McuMgr` command on a high privilege Noise session,
/// and the command's reply is the frame MCUmgr answered with.
///
/// The session is opened by `open` when a frame is first sent, and again
/// after the device has reset into new firmware. `open` finds the device in
/// the scan list, so a device that has changed its address is still reached.
///
/// The library's own timeout for a frame is not applied. `VerdigrisPeripheral`
/// ends a command that has had no reply after `mcuMgrTimeout`.
@MainActor
final class NoiseMcuMgrTransport: @preconcurrency McuMgrTransport {
    /// The library's limit on the first upload chunk. Later chunks are as
    /// long as the buffer size the device reports, which is
    /// `VerdigrisPeripheral.maxMcuMgrFrame`.
    var mtu: Int! = 1024
    let mode: McuMgrTransportMode = .default

    private let open: @MainActor () async throws -> VerdigrisPeripheral
    private var session: VerdigrisPeripheral?
    private var opening: Task<VerdigrisPeripheral, any Error>?
    private var watcher: Task<Void, Never>?
    private var observers: [any ConnectionObserver] = []

    init(open: @escaping @MainActor () async throws -> VerdigrisPeripheral) {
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
        guard frame.count <= VerdigrisPeripheral.maxMcuMgrFrame else {
            throw McuMgrTransportError.insufficientMtu(mtu: 1024)
        }
        let verdigris = try await connected()
        do {
            return try await verdigris.mcuMgr(frame: frame)
        } catch {
            await drop(verdigris)
            throw error
        }
    }

    /// The open session, or a new one.
    private func connected() async throws -> VerdigrisPeripheral {
        if let session {
            return session
        }
        if let opening {
            return try await opening.value
        }
        let task = Task { try await open() }
        opening = task
        defer { opening = nil }
        let verdigris = try await task.value
        session = verdigris
        watcher = Task { [weak self] in
            for await state in verdigris.peripheral.states() where state == .disconnected {
                await self?.drop(verdigris)
                return
            }
        }
        notify(.connected)
        return verdigris
    }

    /// Closes the session, so that the next frame opens a new one, and reports
    /// the disconnection to the library, whose reset step waits for it.
    private func drop(_ verdigris: VerdigrisPeripheral) async {
        guard session === verdigris else { return }
        session = nil
        watcher?.cancel()
        watcher = nil
        await verdigris.close()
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
                _ = try await connected()
                callback(.connected)
            } catch {
                callback(.failed(error))
            }
        }
    }

    func close() {
        observers.removeAll()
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
