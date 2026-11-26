// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Flutter
import Foundation
import iOSMcuManagerLibrary

/// The transport Nordic's MCUmgr library sends its frames through. Each frame
/// is passed to Dart, which sends it on a Noise session and returns the reply.
/// Dart opens the session when a frame is first sent, and again after the
/// device has reset.
///
/// The library calls a transport on the main thread, and Pigeon's calls into
/// Dart are made there too.
final class DartTransport: McuMgrTransport {
    /// The library's limit on the first upload chunk. Later chunks are as
    /// long as the buffer size the device reports, up to `maxFrameLength`.
    var mtu: Int! = 1024
    let mode: McuMgrTransportMode = .default

    private let dart: DfuFlutterApi
    private let maxFrameLength: Int
    private var observers: [ConnectionObserver] = []

    init(dart: DfuFlutterApi, maxFrameLength: Int) {
        self.dart = dart
        self.maxFrameLength = maxFrameLength
    }

    /// The frame is an SMP header and a CBOR body, as on Nordic's Bluetooth
    /// transport.
    func getScheme() -> McuMgrScheme { .ble }

    /// This transport has one mode.
    func switchMode(to newMode: McuMgrTransportMode, with modeParameter: Any?) throws {}

    func send<T: McuMgrResponse>(data: Data, timeout: Int, autoRetry: Bool, callback: @escaping McuMgrCallback<T>) {
        // On this error the library sends shorter upload chunks.
        guard data.count <= maxFrameLength else {
            callback(nil, McuMgrTransportError.insufficientMtu(mtu: 1024))
            return
        }
        Task { @MainActor in
            do {
                let reply = try await dart.exchange(frame: FlutterStandardTypedData(bytes: data))
                let response: T = try McuMgrResponse.buildResponse(scheme: .ble, data: reply.data)
                callback(response, nil)
            } catch {
                callback(nil, error)
            }
        }
    }

    func connect(_ callback: @escaping ConnectionCallback) {
        Task { @MainActor in
            do {
                try await dart.connect()
                callback(.connected)
            } catch {
                callback(.failed(error))
            }
        }
    }

    func close() {
        observers.removeAll()
        Task { @MainActor in
            try? await dart.release()
        }
    }

    /// Dart reports that the session's connection closed. The library's reset
    /// step waits for this.
    func disconnected() {
        for observer in observers {
            observer.transport(self, didChangeStateTo: .disconnected(expected: false))
        }
    }

    func addObserver(_ observer: ConnectionObserver) {
        observers.append(observer)
    }

    func removeObserver(_ observer: ConnectionObserver) {
        observers.removeAll { $0 === observer }
    }
}
