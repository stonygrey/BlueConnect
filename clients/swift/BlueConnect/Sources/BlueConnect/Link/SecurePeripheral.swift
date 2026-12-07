// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation
import SwiftProtobuf

/// The privilege tier a registration grants.
public enum Privilege: Sendable, Equatable {
    case low
    case high

    var proto: Link_Privilege {
        switch self {
        case .low: .low
        case .high: .high
        }
    }
}

/// The device answered a command with a status other than OK.
public struct CommandError: Error, Sendable, CustomStringConvertible {
    public let status: Link_Status
    public let detail: String?

    public init(status: Link_Status, detail: String?) {
        self.status = status
        self.detail = detail.flatMap { $0.isEmpty ? nil : $0 }
    }

    public var description: String {
        let detail = self.detail.map { " (\($0))" } ?? ""
        return "The device rejected the request: \(status)\(detail)"
    }

    public var localizedDescription: String { description }
}

/// The link commands of `proto/link.proto` over a secure link, and `send` for
/// the application's own commands. One command runs at a time. Each request
/// has a new id, and the response with that id is awaited for
/// `BlueConnectOptions.commandTimeout`.
public actor SecurePeripheral {
    /// Cap on a reassembled GATT message. The value is arbitrary and specific
    /// to this implementation; it is not negotiated, so it must equal the
    /// firmware's `SEG_MAX_MESSAGE` and the two should be kept in sync.
    public static let maxFrame = 2304
    public static var maxEncodedRequest: Int { maxFrame - 1 - LinkProtocol.tagLength }
    /// Longer than the firmware's 30 s registration window (`REGISTRATION_WINDOW_SECONDS`),
    /// an arbitrary implementation value. The two should be kept in sync, so
    /// that the app is still waiting when the device answers at the end of the
    /// window.
    static let registerTimeout: Duration = .seconds(40)

    /// The longest MCUmgr frame the device accepts or returns (`DFU_FRAME_MAX`
    /// in dfu.h).
    public static let maxMcuMgrFrame = 2048

    /// Longer than the 30 s the firmware waits for MCUmgr's reply
    /// (`DFU_REPLY_SECONDS` in dfu.c), so that the app is still waiting when
    /// the device reports that MCUmgr did not reply.
    static let mcuMgrTimeout: Duration = .seconds(40)

    /// How long `close` waits, from the moment it sends `Close`, for the
    /// device to disconnect. The firmware disconnects `CLOSE_DELAY_MS`
    /// (gatt_service.c) after its response.
    public static let closeTimeout: Duration = .seconds(1)

    public nonisolated let peripheral: any BlePeripheral
    private let link: SecureLink
    private let commandTimeout: Duration
    private let gate = AsyncGate()
    private var nextId: UInt32 = 0
    private var closed = false

    public init(peripheral: any BlePeripheral, options: BlueConnectOptions, security: LinkSecurity) {
        self.peripheral = peripheral
        commandTimeout = options.commandTimeout
        link = SecureLink(
            peripheral: peripheral, maxFrame: Self.maxFrame, security: security, logPlaintext: options.logPlaintext)
    }

    /// The device's proven static key once a session has been established.
    public var remoteStaticKey: Data? {
        get async { await link.remoteStaticKey }
    }

    /// Runs the Noise handshake now. Without this call, the first command
    /// after connecting runs it.
    public func establish() async throws {
        if closed {
            throw BlueConnectError.invalidOperation("The peripheral has been closed.")
        }
        await gate.acquire()
        defer { Task { await gate.release() } }
        try await link.establish()
    }

    /// Sends one application request and returns the device's response.
    /// `request` is an encoded `Request` of the application's .proto file,
    /// and the return value is an encoded `Response` of that file. This actor
    /// does not decode either one. It adds the request id in front of the
    /// request, and reads the id, status and detail from the response. Those
    /// are fields 1 to 3, which the application's file reserves along with
    /// 100 to 199.
    public func send(_ request: Data) async throws -> Data {
        try await exchange(request, timeout: commandTimeout).raw
    }

    /// Arms the device's 30 s registration window for `privilege` and waits for the
    /// button. Returns the device key to pin.
    public func register(_ privilege: Privilege) async throws -> Data {
        var request = Link_Request()
        request.registerClient.privilege = privilege.proto
        _ = try await invoke(request, expecting: .ack, timeout: Self.registerTimeout)
        return await link.remoteStaticKey!
    }

    public func unregister() async throws {
        var request = Link_Request()
        request.unregisterClient = Link_UnregisterRequest()
        _ = try await invoke(request, expecting: .ack)
    }

    public func enroll(clientPublicKey: Data) async throws {
        var request = Link_Request()
        request.enroll.clientPublicKey = clientPublicKey
        _ = try await invoke(request, expecting: .ack)
    }

    /// Sends one MCUmgr frame (an SMP header and its CBOR body) and returns
    /// the frame MCUmgr on the device replies with. Needs a high privilege
    /// session.
    public func mcuMgr(frame: Data) async throws -> Data {
        precondition(frame.count <= Self.maxMcuMgrFrame, "An MCUmgr frame is at most \(Self.maxMcuMgrFrame) bytes.")
        var request = Link_Request()
        request.mcumgr.frame = frame
        return try await invoke(request, expecting: .mcumgr, timeout: Self.mcuMgrTimeout).mcumgr.frame
    }

    /// Ends the session and releases the peripheral. When the peripheral is
    /// connected and the handshake has run, `Close` is the last request of the
    /// session, and the device disconnects after it has answered.
    /// `BlePeripheral.close` then disconnects from this side if the device
    /// has not done so within `closeTimeout` or has refused the request. No
    /// `Close` is sent while a command is in flight.
    ///
    /// The work runs in a task of its own, which does not take the caller's
    /// cancellation, so a cancelled caller still ends the session with
    /// `Close`.
    public func close() async {
        if closed {
            return
        }
        closed = true
        await Task {
            if peripheral.isConnected, await link.isEstablished, await gate.tryAcquire() {
                await requestClose()
                await gate.release()
            }
            await link.close()
            await peripheral.close()
        }.value
    }

    /// Sends `Close` and waits for the device to disconnect. The wait ends
    /// early when the device refuses the request or the request fails. The
    /// device can disconnect before its response has arrived, and the
    /// request then fails or stays unanswered, so the response and the
    /// disconnection are awaited together.
    private func requestClose() async {
        nextId &+= 1
        let id = nextId
        var request = Link_Request()
        request.id = id
        request.close = Link_CloseRequest()
        guard let body = try? request.serializedData() else {
            return
        }
        let peripheral = self.peripheral
        let link = self.link
        // The stream is opened before the request is written, so the
        // disconnection is not missed.
        let states = peripheral.states()
        // Each task returns whether the device disconnected, or nil when it
        // has nothing to report and the others decide.
        let disconnected = await withTaskGroup(of: Bool?.self) { group in
            group.addTask {
                for await state in states where state == .disconnected {
                    return true
                }
                return nil
            }
            group.addTask {
                do {
                    _ = try await Self.response(to: id, body: body, over: link)
                    return nil
                } catch is CancellationError {
                    return nil
                } catch {
                    if !peripheral.isConnected {
                        return true
                    }
                    IoLog.logger.debug("Close failed (\(String(describing: error))).")
                    return false
                }
            }
            group.addTask {
                try? await Task.sleep(for: Self.closeTimeout)
                return false
            }
            var disconnected = false
            for await outcome in group {
                if let outcome {
                    disconnected = outcome
                    break
                }
            }
            group.cancelAll()
            return disconnected
        }
        if !disconnected {
            IoLog.logger.debug("The device did not disconnect after Close. Disconnecting from this side.")
        }
    }

    private func invoke(
        _ request: Link_Request, expecting expected: Link_Response.OneOf_Result.Case, timeout: Duration? = nil
    ) async throws -> Link_Response {
        let response = try await exchange(try request.serializedData(), timeout: timeout ?? commandTimeout).response
        if response.result?.caseValue != expected {
            throw BlueConnectError.transport(
                "The response carried \(response.result.map { String(describing: $0.caseValue) } ?? "nothing") where \(expected) was expected.")
        }
        return response
    }

    /// Sends `request` with the next request id in front of it, and returns
    /// the response with that id, decoded as a link response and as received.
    /// A field that `link.proto` does not define is skipped by the decoder, so
    /// an application's result does not stop it.
    private func exchange(_ request: Data, timeout commandTimeout: Duration) async throws -> (response: Link_Response, raw: Data) {
        if closed {
            throw BlueConnectError.invalidOperation("The peripheral has been closed.")
        }
        await gate.acquire()
        defer { Task { await gate.release() } }
        nextId &+= 1
        let id = nextId
        var header = Link_Request()
        header.id = id
        let body = try header.serializedData() + request
        if body.count > Self.maxEncodedRequest {
            throw BlueConnectError.invalidOperation(
                "Encoded request is \(body.count) bytes; the maximum is \(Self.maxEncodedRequest) (type + AEAD tag must fit under \(Self.maxFrame)).")
        }
        let link = self.link
        do {
            return try await withTimeout(commandTimeout) {
                try await Self.response(to: id, body: body, over: link)
            }
        } catch is DeadlineExceeded {
            throw BlueConnectError.timeout("The command timed out after \(Int(commandTimeout.seconds))s.")
        }
    }

    /// Sends `body`, a request with `id`, over `link`, and returns the
    /// response with that id. A status other than OK is thrown as a
    /// `CommandError`.
    private static func response(
        to id: UInt32, body: Data, over link: SecureLink
    ) async throws -> (response: Link_Response, raw: Data) {
        try await link.send(body)
        while true {
            let raw = try await link.receive()
            let response: Link_Response
            do {
                response = try Link_Response(serializedBytes: raw)
            } catch {
                throw BlueConnectError.transport("Undecodable frame; the stream is desynchronized.")
            }
            if response.id != id {
                IoLog.logger.debug("Dropping stale response \(response.id) while awaiting \(id).")
                continue
            }
            if response.status != .ok {
                throw CommandError(status: response.status, detail: response.detail)
            }
            return (response, raw)
        }
    }
}

extension Link_Response.OneOf_Result {
    /// The case without its payload, for comparison with the expected result.
    enum Case: Equatable {
        case ack, mcumgr
    }

    var caseValue: Case {
        switch self {
        case .ack: .ack
        case .mcumgr: .mcumgr
        }
    }
}
