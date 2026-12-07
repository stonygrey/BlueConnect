// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation
import Torann

/// Encrypted, mutually authenticated link over a peripheral, as initiator. With
/// a pinned peer key it opens with Noise IK. Otherwise Noise XX runs and any
/// pin is checked at message 2. After the handshake every message is sealed as
/// a `0x02` frame. The responder is the firmware, and the tests use Torann's
/// responder.
public actor SecureLink {
    /// Bound into the handshake transcript. Framing is below this layer.
    public static let prologue = Data("BlueConnectLink/1".utf8)
    /// The handshake payload, which is empty.
    public static let handshakePayload = Data()
    public static let handshakeMessage1Length = LinkProtocol.keyLength
    public static let handshakeMessage2Length =
        LinkProtocol.keyLength + LinkProtocol.keyLength + LinkProtocol.tagLength + handshakePayload.count + LinkProtocol.tagLength
    public static let handshakeMessage3Length =
        LinkProtocol.keyLength + LinkProtocol.tagLength + handshakePayload.count + LinkProtocol.tagLength
    /// Message 3 when its payload is an endorsement.
    public static let handshakeMessage3EndorsedLength =
        LinkProtocol.keyLength + LinkProtocol.tagLength + ClientEndorsement.blobLength + LinkProtocol.tagLength
    public static let ikHandshakeMessage1Length =
        LinkProtocol.keyLength + LinkProtocol.keyLength + LinkProtocol.tagLength + handshakePayload.count + LinkProtocol.tagLength
    public static let ikHandshakeMessage2Length = LinkProtocol.keyLength + handshakePayload.count + LinkProtocol.tagLength

    private let segments: SegmentLink
    private let security: LinkSecurity
    private let logPlaintext: Bool
    private var transport: Transport?
    private var closed = false

    /// The peer's proven static key; available once the handshake has completed.
    public private(set) var remoteStaticKey: Data?

    /// With `logPlaintext` set, `send` logs each message before it is sealed
    /// and `receive` logs each one after it is opened, as `IoLog.plain`
    /// lines. A handshake message passes through neither method and has no
    /// plaintext line.
    public init(peripheral: any BlePeripheral, maxFrame: Int, security: LinkSecurity, logPlaintext: Bool = false) {
        segments = SegmentLink(peripheral: peripheral, maxMessage: maxFrame)
        self.security = security
        self.logPlaintext = logPlaintext
    }

    public var isEstablished: Bool { transport != nil }

    /// Runs the handshake, IK when a peer key is pinned and XX otherwise,
    /// before any traffic flows.
    public func establish() async throws {
        if closed {
            throw BlueConnectError.invalidOperation("The secure link has been closed.")
        }
        if isEstablished {
            return
        }
        let staticKeyPair = try LinkProtocol.xx.createKeyPair(privateKey: security.identity.privateKey)
        defer { staticKeyPair.close() }
        var handshake: HandshakeState?
        defer { handshake?.close() }
        let split: Transport?
        if let pin = security.pinnedPeerKey {
            // IK: message 1 proves this identity and shows we hold the peer's
            // key, and the reply completes the session. A stale pin fails on
            // the device, which sends nothing, so the caller times out.
            let state = try step {
                try LinkProtocol.ik.createHandshake(
                    initiator: true, prologue: Self.prologue, localStatic: staticKeyPair, remoteStatic: pin)
            }
            handshake = state
            let message1 = try step { try state.writeMessage(payload: Self.handshakePayload) }
            try await writeTyped(FrameType.handshake, message1.message)
            let message2 = try await readHandshakeFrame()
            try Self.expectHandshakeLength(message2, Self.ikHandshakeMessage2Length, number: 2)
            let read2 = try step { try state.readMessage(message2) }
            try Self.expectHandshakePayload(read2.payload)
            split = read2.transport
        } else {
            let state = try step {
                try LinkProtocol.xx.createHandshake(initiator: true, prologue: Self.prologue, localStatic: staticKeyPair)
            }
            handshake = state
            let message1 = try step { try state.writeMessage() }
            try await writeTyped(FrameType.handshake, message1.message)
            let message2 = try await readHandshakeFrame()
            try Self.expectHandshakeLength(message2, Self.handshakeMessage2Length, number: 2)
            let read2 = try step { try state.readMessage(message2) }
            try Self.expectHandshakePayload(read2.payload)
            try verifyPeer(try state.remoteStaticPublicKey)
            // The endorsement goes in XX message 3 only. An IK handshake
            // has no message 3 and always sends the single byte.
            let payload3 = security.endorsement.flatMap { ClientEndorsement.isBlob($0) ? $0 : nil } ?? Self.handshakePayload
            let message3 = try step { try state.writeMessage(payload: payload3) }
            try await writeTyped(FrameType.handshake, message3.message)
            split = message3.transport
        }
        guard let split else {
            throw BlueConnectError.linkSecurity("The handshake completed without producing a transport.")
        }
        remoteStaticKey = try handshake?.remoteStaticPublicKey
        transport = split
        IoLog.logger.info("Secure link established; peer static key \(IoLog.hex(self.remoteStaticKey ?? Data()), privacy: .public).")
    }

    public func send(_ message: Data) async throws {
        try await establish()
        if logPlaintext {
            IoLog.log(IoLog.plain("write", bytes: message))
        }
        let sealed = try step { try transport!.writeMessage(payload: message) }
        try await writeTyped(FrameType.encrypted, sealed)
    }

    public func receive() async throws -> Data {
        try await establish()
        while true {
            let (type, payload) = try await readTyped()
            if type == FrameType.encrypted {
                let message: Data
                do {
                    message = try transport!.readMessage(payload)
                } catch {
                    throw BlueConnectError.linkSecurity("AEAD authentication failed; the frame was forged, corrupted, or replayed.")
                }
                if logPlaintext {
                    IoLog.log(IoLog.plain("read", bytes: message))
                }
                return message
            }
            if type == FrameType.plaintext {
                throw BlueConnectError.linkSecurity("Plaintext frame on a secure link.")
            }
            IoLog.logger.debug("Ignoring frame type \(type) on an established secure link.")
        }
    }

    public func close() {
        if closed {
            return
        }
        closed = true
        transport?.close()
        transport = nil
    }

    private func verifyPeer(_ remoteStatic: Data?) throws {
        // Torann leaves non-contributory-key checks to the application (Noise
        // spec §12.1); an all-zero static is never a legitimate identity.
        guard let remoteStatic, remoteStatic.contains(where: { $0 != 0 }) else {
            throw BlueConnectError.linkSecurity("Peer presented an all-zero static key.")
        }
        if let pin = security.pinnedPeerKey, remoteStatic != pin {
            throw BlueConnectError.linkSecurity("Peer's static key does not match the registered key.")
        }
    }

    /// Runs one Torann step, mapping its failures into the link taxonomy.
    private func step<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as TorannError {
            throw BlueConnectError.linkSecurity("The handshake failed: \(error.message)")
        }
    }

    private static func expectHandshakeLength(_ message: Data, _ expected: Int, number: Int) throws {
        if message.count != expected {
            throw BlueConnectError.linkSecurity("Handshake message \(number) is \(message.count) bytes; expected \(expected).")
        }
    }

    private static func expectHandshakePayload(_ payload: Data) throws {
        if payload != handshakePayload {
            throw BlueConnectError.linkSecurity("Handshake payload does not match the protocol constant.")
        }
    }

    private func writeTyped(_ type: UInt8, _ payload: Data) async throws {
        let bundled = FrameType.bundle(type, payload)
        IoLog.log(IoLog.message("write", type: type, bytes: bundled))
        try await segments.write(bundled)
    }

    private func readTyped() async throws -> (type: UInt8, payload: Data) {
        let bundled = try await segments.read()
        let (type, payload) = try FrameType.split(bundled)
        IoLog.log(IoLog.message("read", type: type, bytes: bundled))
        return (type, payload)
    }

    private func readHandshakeFrame() async throws -> Data {
        let (type, payload) = try await readTyped()
        if type != FrameType.handshake {
            throw BlueConnectError.linkSecurity("Expected a handshake frame but received type \(type).")
        }
        return payload
    }
}
