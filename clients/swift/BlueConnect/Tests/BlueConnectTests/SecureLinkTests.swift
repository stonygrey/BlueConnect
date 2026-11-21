// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import XCTest

/// The initiator against Torann's responder over the loopback pipe. Checks
/// the pattern selection and the message lengths the firmware enforces.
final class SecureLinkTests: XCTestCase {
    func testUnpinnedInitiatorRunsXxAndLearnsTheDeviceKey() async throws {
        let (app, dev) = LoopbackPipe.pair(mtu: 20)
        let device = try FakeDevice(pipe: dev)
        device.start()
        defer { device.stop() }
        let link = SecureLink(
            peripheral: app, maxFrame: VerdigrisPeripheral.maxFrame,
            security: LinkSecurity(identity: try LinkIdentity.generate(), pinnedPeerKey: nil))
        try await link.establish()
        let remote = await link.remoteStaticKey
        XCTAssertEqual(remote, device.identity.publicKey)
        // One sealed round trip so that the device has consumed message 3
        // before its record of the handshake is read.
        var request = Verdigris_Request()
        request.id = 1
        request.getSerialNumber = Verdigris_GetSerialNumberRequest()
        try await link.send(try request.serializedData())
        _ = try await link.receive()
        XCTAssertEqual(device.observedPattern, "XX")
        XCTAssertEqual(device.observedHandshakeLengths, [32, 96, 64])
    }

    private func endorsement(for publicKey: Data) -> Data {
        Data([ClientEndorsement.version]) + publicKey + Data(repeating: 0xA5, count: ClientEndorsement.signatureLength)
    }

    private func roundTrip(_ link: SecureLink) async throws {
        var request = Verdigris_Request()
        request.id = 1
        request.getSerialNumber = Verdigris_GetSerialNumberRequest()
        try await link.send(try request.serializedData())
        _ = try await link.receive()
    }

    /// An unpinned initiator with an endorsement sends it as the payload of
    /// XX message 3, which is then 161 bytes.
    func testAnEndorsementIsSentInXxMessage3() async throws {
        let (app, dev) = LoopbackPipe.pair(mtu: 20)
        let device = try FakeDevice(pipe: dev)
        device.start()
        defer { device.stop() }
        let identity = try LinkIdentity.generate()
        let blob = endorsement(for: identity.publicKey)
        XCTAssertTrue(ClientEndorsement.isBlob(blob, for: identity.publicKey))
        let link = SecureLink(
            peripheral: app, maxFrame: VerdigrisPeripheral.maxFrame,
            security: LinkSecurity(identity: identity, pinnedPeerKey: nil, endorsement: blob))
        try await link.establish()
        try await roundTrip(link)
        XCTAssertEqual(device.observedMessage3Payload, blob)
        XCTAssertEqual(device.observedHandshakeLengths, [32, 96, SecureLink.handshakeMessage3EndorsedLength])
        XCTAssertEqual(SecureLink.handshakeMessage3EndorsedLength, 161)
    }

    /// A stored value that does not have the endorsement layout is not sent.
    func testAMalformedEndorsementIsNotSent() async throws {
        let (app, dev) = LoopbackPipe.pair(mtu: 20)
        let device = try FakeDevice(pipe: dev)
        device.start()
        defer { device.stop() }
        let link = SecureLink(
            peripheral: app, maxFrame: VerdigrisPeripheral.maxFrame,
            security: LinkSecurity(identity: try LinkIdentity.generate(), pinnedPeerKey: nil, endorsement: Data(count: 40)))
        try await link.establish()
        try await roundTrip(link)
        XCTAssertEqual(device.observedMessage3Payload, SecureLink.handshakePayload)
    }

    /// IK has no message 3, so a pinned initiator does not send its endorsement.
    func testAPinnedInitiatorDoesNotSendItsEndorsement() async throws {
        let (app, dev) = LoopbackPipe.pair(mtu: 20)
        let device = try FakeDevice(pipe: dev)
        device.start()
        defer { device.stop() }
        let identity = try LinkIdentity.generate()
        let link = SecureLink(
            peripheral: app, maxFrame: VerdigrisPeripheral.maxFrame,
            security: LinkSecurity(identity: identity, pinnedPeerKey: device.identity.publicKey, endorsement: endorsement(for: identity.publicKey)))
        try await link.establish()
        XCTAssertEqual(device.observedHandshakeLengths, [96, 48])
        XCTAssertNil(device.observedMessage3Payload)
    }

    func testAnEndorsementForAnotherKeyIsNotOneForThisKey() throws {
        let blob = endorsement(for: try LinkIdentity.generate().publicKey)
        XCTAssertTrue(ClientEndorsement.isBlob(blob))
        XCTAssertFalse(ClientEndorsement.isBlob(blob, for: try LinkIdentity.generate().publicKey))
    }

    func testPinnedInitiatorRunsIk() async throws {
        let (app, dev) = LoopbackPipe.pair(mtu: 20)
        let device = try FakeDevice(pipe: dev)
        device.start()
        defer { device.stop() }
        let link = SecureLink(
            peripheral: app, maxFrame: VerdigrisPeripheral.maxFrame,
            security: LinkSecurity(identity: try LinkIdentity.generate(), pinnedPeerKey: device.identity.publicKey))
        try await link.establish()
        let remote = await link.remoteStaticKey
        XCTAssertEqual(remote, device.identity.publicKey)
        XCTAssertEqual(device.observedPattern, "IK")
        XCTAssertEqual(device.observedHandshakeLengths, [96, 48])
    }

    func testSealedMessagesRoundTrip() async throws {
        let (app, dev) = LoopbackPipe.pair(mtu: 20)
        let device = try FakeDevice(pipe: dev)
        device.start()
        defer { device.stop() }
        let link = SecureLink(
            peripheral: app, maxFrame: VerdigrisPeripheral.maxFrame,
            security: LinkSecurity(identity: try LinkIdentity.generate(), pinnedPeerKey: nil))
        var request = Verdigris_Request()
        request.id = 7
        request.echo.payload = payload(300)
        try await link.send(try request.serializedData())
        let reply = try Verdigris_Response(serializedBytes: try await link.receive())
        XCTAssertEqual(reply.id, 7)
        XCTAssertEqual(reply.echo.payload, payload(300))
    }

    func testSendAfterCloseIsRejected() async throws {
        let (app, _) = LoopbackPipe.pair(mtu: 20)
        let link = SecureLink(
            peripheral: app, maxFrame: VerdigrisPeripheral.maxFrame,
            security: LinkSecurity(identity: try LinkIdentity.generate(), pinnedPeerKey: nil))
        await link.close()
        await assertThrows(try await link.send(Data([1]))) { error in
            if case .invalidOperation = error { return true }
            return false
        }
    }

    func testIdentityDerivesThePublicKey() throws {
        let identity = try LinkIdentity.generate()
        let again = try LinkIdentity(privateKey: identity.privateKey)
        XCTAssertEqual(again.publicKey, identity.publicKey)
        XCTAssertEqual(identity.publicKey.count, 32)
        XCTAssertThrowsError(try LinkIdentity(privateKey: Data(repeating: 1, count: 31)))
    }
}
