// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import XCTest

/// Commands against the in-process device: id matching, status mapping,
/// stale responses, result-type checks, and the command timeout.
final class SecurePeripheralTests: XCTestCase {
    private func makePair(
        handler: @escaping FakeDevice.Handler = FakeDevice.echoHandler, commandTimeout: Duration = .seconds(5)
    ) throws -> (SecurePeripheral, FakeDevice) {
        let (app, dev) = LoopbackPipe.pair(mtu: 20)
        let device = try FakeDevice(pipe: dev, handler: handler)
        device.start()
        var options = BlueConnectOptions()
        options.commandTimeout = commandTimeout
        let peripheral = SecurePeripheral(
            peripheral: app, options: options,
            security: LinkSecurity(identity: try LinkIdentity.generate(), pinnedPeerKey: nil))
        return (peripheral, device)
    }

    /// An application request with one field: number 4, holding `content`.
    /// The library does not decode it, so the content is not a message.
    private func applicationRequest(_ content: Data) -> Data {
        var length = content.count
        var varint = Data()
        while length >= 0x80 {
            varint.append(UInt8(length & 0x7F) | 0x80)
            length >>= 7
        }
        varint.append(UInt8(length))
        return Data([0x22]) + varint + content
    }

    private static func response(_ id: UInt32, _ status: Link_Status = .ok, detail: String = "") -> Link_Response {
        var response = Link_Response()
        response.id = id
        response.status = status
        response.detail = detail
        return response
    }

    func testAnApplicationRequestRoundTripsThroughTheSecureLink() async throws {
        let (peripheral, device) = try makePair()
        defer { device.stop() }
        let request = applicationRequest(payload(1536))
        let reply = try await peripheral.send(request)
        // The device's id and status are in front of the application's fields.
        XCTAssertEqual(reply.suffix(request.count), request)
        XCTAssertEqual(try Link_Response(serializedBytes: reply).status, .ok)
        let remote = await peripheral.remoteStaticKey
        XCTAssertEqual(remote, device.identity.publicKey)
    }

    func testEstablishRunsTheHandshakeBeforeACommand() async throws {
        let (peripheral, device) = try makePair()
        defer { device.stop() }
        try await peripheral.establish()
        let remote = await peripheral.remoteStaticKey
        XCTAssertEqual(remote, device.identity.publicKey)
    }

    func testRequestIdsIncrementAndTheReplyIsMatched() async throws {
        let seen = IdRecorder()
        let (peripheral, device) = try makePair(handler: { request, raw in
            seen.record(request.id)
            return FakeDevice.echoHandler(request, raw)
        })
        defer { device.stop() }
        _ = try await peripheral.send(applicationRequest(Data([1])))
        try await peripheral.unregister()
        XCTAssertEqual(seen.ids, [1, 2])
    }

    func testStatusOtherThanOkBecomesCommandError() async throws {
        let (peripheral, device) = try makePair(handler: { request, _ in
            [try! Self.response(request.id, .permissionDenied, detail: "high privilege required").serializedData()]
        })
        defer { device.stop() }
        do {
            _ = try await peripheral.send(applicationRequest(Data([1])))
            XCTFail("expected CommandError")
        } catch let error as CommandError {
            XCTAssertEqual(error.status, .permissionDenied)
            XCTAssertEqual(error.detail, "high privilege required")
            XCTAssertEqual(error.description, "The device rejected the request: permissionDenied (high privilege required)")
        }
    }

    func testStaleResponsesAreDropped() async throws {
        let (peripheral, device) = try makePair(handler: { request, _ in
            var stale = Self.response(request.id + 100)
            stale.mcumgr.frame = Data("stale".utf8)
            var real = Self.response(request.id)
            real.mcumgr.frame = Data("real".utf8)
            return [try! stale.serializedData(), try! real.serializedData()]
        })
        defer { device.stop() }
        let frame = try await peripheral.mcuMgr(frame: Data([0]))
        XCTAssertEqual(frame, Data("real".utf8))
    }

    func testWrongResultTypeIsATransportError() async throws {
        let (peripheral, device) = try makePair(handler: { request, _ in
            var response = Self.response(request.id)
            response.ack = Link_AckResponse()
            return [try! response.serializedData()]
        })
        defer { device.stop() }
        await assertThrows(try await peripheral.mcuMgr(frame: Data([0]))) { error in
            if case .transport(let message) = error { return message.contains("where mcumgr was expected") }
            return false
        }
    }

    func testCommandTimesOutWhenTheDeviceIsSilent() async throws {
        let (peripheral, device) = try makePair(handler: { _, _ in [] }, commandTimeout: .milliseconds(200))
        defer { device.stop() }
        await assertThrows(try await peripheral.unregister()) { error in
            if case .timeout(let message) = error { return message.contains("timed out after 0s") }
            return false
        }
    }

    func testRegisterReturnsTheDeviceKey() async throws {
        let (peripheral, device) = try makePair()
        defer { device.stop() }
        let key = try await peripheral.register(.high)
        XCTAssertEqual(key, device.identity.publicKey)
    }

    func testOversizeRequestIsRejectedBeforeSending() async throws {
        let (peripheral, device) = try makePair()
        defer { device.stop() }
        await assertThrows(try await peripheral.send(Data(count: SecurePeripheral.maxEncodedRequest))) { error in
            if case .invalidOperation(let message) = error { return message.contains("Encoded request") }
            return false
        }
    }
}

/// `SecurePeripheral.close` against the in-process device: `Close` is the
/// last request, and the wait for the device's disconnection ends on the
/// disconnection, a failed or refused request, or `closeTimeout`.
final class SecurePeripheralCloseTests: XCTestCase {
    /// A session whose device records the command of each request and
    /// answers it through `handler`, and calls `onClose` before it answers
    /// `Close`.
    private func makePair(
        handler: @escaping FakeDevice.Handler = FakeDevice.echoHandler, onClose: @escaping FakeDevice.OnClose
    ) throws -> (SecurePeripheral, FakeDevice, LoopbackPipe, CommandRecorder) {
        let (app, dev) = LoopbackPipe.pair(mtu: 20)
        let commands = CommandRecorder()
        let device = try FakeDevice(
            pipe: dev,
            handler: { request, raw in
                commands.record(request.op)
                return handler(request, raw)
            }, onClose: onClose)
        device.start()
        let peripheral = SecurePeripheral(
            peripheral: app, options: BlueConnectOptions(),
            security: LinkSecurity(identity: try LinkIdentity.generate(), pinnedPeerKey: nil))
        return (peripheral, device, app, commands)
    }

    private func timeClose(_ peripheral: SecurePeripheral) async -> Duration {
        await ContinuousClock().measure { await peripheral.close() }
    }

    func testCloseSendsCloseLastAndReturnsWhenTheDeviceDisconnects() async throws {
        let (peripheral, device, app, commands) = try makePair(onClose: { $0.dropped() })
        defer { device.stop() }
        try await peripheral.unregister()
        let elapsed = await timeClose(peripheral)
        XCTAssertEqual(commands.names, ["unregister", "close"])
        // The device had disconnected, so the pipe was not connected when it was closed.
        XCTAssertEqual(app.connectedAtClose, false)
        XCTAssertLessThan(elapsed, SecurePeripheral.closeTimeout)
    }

    func testCloseReturnsWhenTheDisconnectionFailsTheRequest() async throws {
        let (peripheral, device, app, _) = try makePair(onClose: { $0.droppedDuringRead() })
        defer { device.stop() }
        try await peripheral.establish()
        let elapsed = await timeClose(peripheral)
        XCTAssertEqual(app.connectedAtClose, false)
        XCTAssertLessThan(elapsed, SecurePeripheral.closeTimeout)
    }

    func testCloseDoesNotWaitWhenTheDeviceRefusesClose() async throws {
        let (peripheral, device, app, commands) = try makePair(
            handler: { request, _ in
                var response = Link_Response()
                response.id = request.id
                response.status = .unknownOp
                return [try! response.serializedData()]
            }, onClose: { _ in })
        defer { device.stop() }
        try await peripheral.establish()
        let elapsed = await timeClose(peripheral)
        XCTAssertEqual(commands.names, ["close"])
        XCTAssertEqual(app.connectedAtClose, true)
        XCTAssertLessThan(elapsed, SecurePeripheral.closeTimeout)
    }

    func testCloseWaitsForTheTimeoutWhenTheDeviceStaysConnected() async throws {
        let (peripheral, device, app, _) = try makePair(onClose: { _ in })
        defer { device.stop() }
        try await peripheral.establish()
        let elapsed = await timeClose(peripheral)
        XCTAssertEqual(app.connectedAtClose, true)
        XCTAssertGreaterThanOrEqual(elapsed, SecurePeripheral.closeTimeout)
    }

    func testCloseSendsNothingBeforeTheHandshake() async throws {
        let (peripheral, device, app, commands) = try makePair(onClose: { _ in })
        defer { device.stop() }
        await peripheral.close()
        XCTAssertEqual(app.connectedAtClose, true)
        XCTAssertEqual(commands.names, [])
        XCTAssertEqual(device.observedHandshakeLengths, [])
    }

    func testCloseSendsCloseWhenTheCallingTaskWasCancelled() async throws {
        let (peripheral, device, app, commands) = try makePair(onClose: { $0.dropped() })
        defer { device.stop() }
        try await peripheral.establish()
        let caller = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await peripheral.close()
        }
        await caller.value
        XCTAssertEqual(commands.names, ["close"])
        XCTAssertEqual(app.connectedAtClose, false)
    }
}

/// The command of each request a device received, in order.
final class CommandRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    func record(_ op: Link_Request.OneOf_Op?) {
        let name =
            switch op {
            case .registerClient: "register"
            case .unregisterClient: "unregister"
            case .enroll: "enroll"
            case .mcumgr: "mcumgr"
            case .close: "close"
            case nil: "application"
            }
        lock.lock()
        recorded.append(name)
        lock.unlock()
    }

    var names: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}

final class IdRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [UInt32] = []

    func record(_ id: UInt32) {
        lock.lock()
        recorded.append(id)
        lock.unlock()
    }

    var ids: [UInt32] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}
