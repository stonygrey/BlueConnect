// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import XCTest

/// The `plain` line, and the stream of `IoLog.lines()`, read while a session
/// runs against the in-process device. The device's `SegmentLink` logs to the
/// same stream, so a test reads the `message` and `plain` lines, which only
/// the central's `SecureLink` logs.
final class IoLogTests: XCTestCase {
    private func makePair(logPlaintext: Bool?) throws -> (SecurePeripheral, FakeDevice) {
        let (app, dev) = LoopbackPipe.pair(mtu: 20)
        let device = try FakeDevice(pipe: dev)
        device.start()
        var options = BlueConnectOptions()
        if let logPlaintext {
            options.logPlaintext = logPlaintext
        }
        let peripheral = SecurePeripheral(
            peripheral: app, options: options,
            security: LinkSecurity(identity: try LinkIdentity.generate(), pinnedPeerKey: nil))
        return (peripheral, device)
    }

    /// The lines that `stream` holds. Cancelling the task ends the stream
    /// after the lines it already holds have been read.
    private func held(_ stream: AsyncStream<IoLog.Line>) async -> [IoLog.Line] {
        let reading = Task {
            var lines: [IoLog.Line] = []
            for await line in stream {
                lines.append(line)
            }
            return lines
        }
        reading.cancel()
        return await reading.value
    }

    /// The `message` lines of sealed frames and the `plain` lines, which are
    /// the lines of the requests and responses.
    private func exchanged(_ lines: [IoLog.Line]) -> [String] {
        lines.map(\.text).filter { $0.contains(" plain ") || $0.contains(" type=02 ") }
    }

    func testThePlainLineHasTheDirectionTheLengthAndUppercaseHex() {
        XCTAssertEqual(IoLog.plain("write", bytes: Data([0x08, 0x01, 0xAB])), "_BLE_IO plain write len=3 hex=0801AB")
        XCTAssertEqual(IoLog.plain("read", bytes: Data()), "_BLE_IO plain read len=0 hex=")
    }

    func testLogPlaintextIsOnByDefault() {
        XCTAssertTrue(BlueConnectOptions().logPlaintext)
    }

    func testASessionCreatedWithLogPlaintextLogsEachRequestAndResponse() async throws {
        let (peripheral, device) = try makePair(logPlaintext: true)
        defer { device.stop() }
        let stream = IoLog.lines()
        let before = Date()
        // Field 4 of an application request, holding two bytes.
        let request = Data([0x22, 0x02, 0x68, 0x69])
        let reply = try await peripheral.send(request)

        let lines = await held(stream)
        let texts = exchanged(lines)
        // The request id 1 is in front of the request.
        let sent = Data([0x08, 0x01]) + request
        XCTAssertEqual(texts.count, 4)
        XCTAssertEqual(texts[0], IoLog.plain("write", bytes: sent))
        XCTAssertTrue(texts[1].hasPrefix("_BLE_IO message write type=02 len=\(1 + sent.count + LinkProtocol.tagLength) "))
        XCTAssertTrue(texts[2].hasPrefix("_BLE_IO message read type=02 len=\(1 + reply.count + LinkProtocol.tagLength) "))
        XCTAssertEqual(texts[3], IoLog.plain("read", bytes: reply))
        // The sealed frame does not hold the request as it was sent.
        XCTAssertFalse(texts[1].contains(IoLog.hex(sent)))

        // The handshake has message lines and no plain line.
        XCTAssertEqual(lines.filter { $0.text.contains(" message ") && $0.text.contains(" type=01 ") }.count, 3)
        XCTAssertEqual(lines.filter { $0.text.contains(" plain ") }.count, 2)
        XCTAssertTrue(lines.contains { $0.text.hasPrefix("_BLE_IO segment write ") })
        XCTAssertTrue(lines.contains { $0.text.hasPrefix("_BLE_IO segment read ") })
        let after = Date()
        XCTAssertTrue(lines.allSatisfy { $0.time >= before && $0.time <= after })
        XCTAssertEqual(lines.map(\.time), lines.map(\.time).sorted())
    }

    func testASessionCreatedWithLogPlaintextFalseLogsNoPlainLine() async throws {
        let (peripheral, device) = try makePair(logPlaintext: false)
        defer { device.stop() }
        let stream = IoLog.lines()
        _ = try await peripheral.send(Data([0x22, 0x02, 0x68, 0x69]))
        try await peripheral.unregister()

        let texts = exchanged(await held(stream))
        XCTAssertEqual(texts.count, 4)
        XCTAssertTrue(texts.allSatisfy { $0.contains(" message ") })
    }

    func testEveryStreamReceivesEachLineAndAnEndedStreamReceivesNoMore() async throws {
        let (peripheral, device) = try makePair(logPlaintext: true)
        defer { device.stop() }
        let first = IoLog.lines()
        let second = IoLog.lines()
        try await peripheral.establish()

        let firstLines = await held(first)
        XCTAssertFalse(firstLines.isEmpty)

        // `first` has ended, and `second` goes on.
        try await peripheral.unregister()
        let secondLines = await held(second)
        XCTAssertEqual(Array(secondLines.prefix(firstLines.count)), firstLines)
        XCTAssertEqual(exchanged(secondLines).count, 4)
        XCTAssertEqual(exchanged(firstLines).count, 0)
    }
}
