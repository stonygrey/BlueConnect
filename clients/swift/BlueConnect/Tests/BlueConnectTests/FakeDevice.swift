// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
import Torann

/// A responder on the far end of a `LoopbackPipe`. It runs Torann's
/// responder side of the handshake, XX or IK by the length of message 1, and
/// answers each sealed request through `handler`. It checks the lengths and the
/// empty payload as the firmware does.
///
/// Before it answers `Close`, it calls `onClose` with the app's end of the
/// pipe. Without `onClose` it disconnects that end, as the firmware ends the
/// connection after `Close`.
final class FakeDevice: @unchecked Sendable {
    /// Answers one request. `raw` is the request as it was received, which an
    /// application request needs, because `Link_Request` decodes only the id
    /// of one. Each element returned is one encoded response.
    typealias Handler = @Sendable (_ request: Link_Request, _ raw: Data) -> [Data]
    typealias OnClose = @Sendable (_ app: LoopbackPipe) -> Void

    let identity: LinkIdentity
    private let pipe: LoopbackPipe
    private let handler: Handler
    private let onClose: OnClose
    private let lock = NSLock()
    private var handshakeLengths: [Int] = []
    private var pattern = ""
    private var message3Payload: Data?
    private var task: Task<Void, any Error>?

    init(
        pipe: LoopbackPipe, identity: LinkIdentity? = nil, handler: @escaping Handler = FakeDevice.echoHandler,
        onClose: @escaping OnClose = { $0.dropped() }
    ) throws {
        self.pipe = pipe
        self.identity = try identity ?? LinkIdentity.generate()
        self.handler = handler
        self.onClose = onClose
    }

    /// The lengths of the handshake messages, in order, as the device saw them.
    var observedHandshakeLengths: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return handshakeLengths
    }

    /// The payload of XX message 3, which is the single byte or an endorsement.
    var observedMessage3Payload: Data? {
        lock.lock()
        defer { lock.unlock() }
        return message3Payload
    }

    var observedPattern: String {
        lock.lock()
        defer { lock.unlock() }
        return pattern
    }

    func start() {
        task = Task { try await self.serve() }
    }

    func stop() {
        task?.cancel()
    }

    /// Acknowledges the link commands, returns an MCUmgr frame as it was
    /// sent, and answers an application request with the request's own
    /// fields, so that a test reads back what it sent.
    static let echoHandler: Handler = { request, raw in
        var response = Link_Response()
        response.id = request.id
        response.status = .ok
        switch request.op {
        case .registerClient, .unregisterClient, .enroll, .close:
            response.ack = Link_AckResponse()
        case .mcumgr(let mcumgr):
            response.mcumgr.frame = mcumgr.frame
        case nil:
            var header = Link_Request()
            header.id = request.id
            let prefix = (try? header.serializedData().count) ?? 0
            return [((try? response.serializedData()) ?? Data()) + raw.dropFirst(prefix)]
        }
        return [(try? response.serializedData()) ?? Data()]
    }

    private func serve() async throws {
        let segments = SegmentLink(peripheral: pipe, maxMessage: SecurePeripheral.maxFrame)
        let keyPair = try LinkProtocol.xx.createKeyPair(privateKey: identity.privateKey)
        defer { keyPair.close() }
        while !Task.isCancelled {
            let frame = try await segments.read()
            let (type, message1) = try FrameType.split(frame)
            guard type == FrameType.handshake else { continue }
            record(message1.count)
            let transport: Transport
            if message1.count == SecureLink.ikHandshakeMessage1Length {
                setPattern("IK")
                let handshake = try LinkProtocol.ik.createHandshake(
                    initiator: false, prologue: SecureLink.prologue, localStatic: keyPair)
                defer { handshake.close() }
                let read1 = try handshake.readMessage(message1)
                precondition(read1.payload == SecureLink.handshakePayload, "IK message 1 payload")
                let write2 = try handshake.writeMessage(payload: SecureLink.handshakePayload)
                record(write2.message.count)
                try await segments.write(FrameType.bundle(FrameType.handshake, write2.message))
                transport = write2.transport!
            } else {
                setPattern("XX")
                precondition(message1.count == SecureLink.handshakeMessage1Length, "XX message 1 length")
                let handshake = try LinkProtocol.xx.createHandshake(
                    initiator: false, prologue: SecureLink.prologue, localStatic: keyPair)
                defer { handshake.close() }
                _ = try handshake.readMessage(message1)
                let write2 = try handshake.writeMessage(payload: SecureLink.handshakePayload)
                record(write2.message.count)
                try await segments.write(FrameType.bundle(FrameType.handshake, write2.message))
                let frame3 = try await segments.read()
                let (type3, message3) = try FrameType.split(frame3)
                precondition(type3 == FrameType.handshake, "XX message 3 type")
                record(message3.count)
                let read3 = try handshake.readMessage(message3)
                // A device without a CA root accepts a well-formed
                // endorsement and ignores it.
                precondition(
                    read3.payload == SecureLink.handshakePayload || ClientEndorsement.isBlob(read3.payload),
                    "XX message 3 payload")
                recordMessage3(read3.payload)
                transport = read3.transport!
            }
            defer { transport.close() }
            // Sealed traffic until the next handshake message 1 supersedes the session.
            while !Task.isCancelled {
                let sealedFrame = try await segments.read()
                let (sealedType, sealed) = try FrameType.split(sealedFrame)
                if sealedType == FrameType.handshake {
                    break
                }
                guard sealedType == FrameType.encrypted else { continue }
                let plaintext = try transport.readMessage(sealed)
                let request = try Link_Request(serializedBytes: plaintext)
                if case .close = request.op, let app = pipe.peer {
                    onClose(app)
                }
                for body in handler(request, plaintext) {
                    let out = try transport.writeMessage(payload: body)
                    try await segments.write(FrameType.bundle(FrameType.encrypted, out))
                }
            }
        }
    }

    private func recordMessage3(_ payload: Data) {
        lock.lock()
        defer { lock.unlock() }
        message3Payload = payload
    }

    private func record(_ length: Int) {
        lock.lock()
        handshakeLengths.append(length)
        lock.unlock()
    }

    private func setPattern(_ value: String) {
        lock.lock()
        pattern = value
        lock.unlock()
    }
}
