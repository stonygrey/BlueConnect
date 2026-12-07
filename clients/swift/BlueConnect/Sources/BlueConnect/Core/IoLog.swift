// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation
import os

/// The device I/O log lines, in the exact format `zaffre trace` parses. Lines go
/// to the unified log under the `com.stonygrey.blueconnect` subsystem;
/// `log show --predicate 'subsystem == "com.stonygrey.blueconnect"'`
/// recovers them.
///
/// A process cannot read its own unified log as it is written, so `log`
/// also yields each line to every stream that `lines()` has returned.
public enum IoLog {
    public static let prefix = "_BLE_IO"
    public static let logger = Logger(subsystem: "com.stonygrey.blueconnect", category: "io")

    /// One `_BLE_IO` line, from the prefix to the end of the hex, and the
    /// time at which `log` was called with it.
    public struct Line: Sendable, Equatable {
        public let time: Date
        public let text: String

        public init(time: Date, text: String) {
            self.time = time
            self.text = text
        }
    }

    /// The continuations of the streams that `lines()` has returned, each
    /// under the number it was added with.
    private struct Subscribers: Sendable {
        var next = 0
        var continuations: [Int: AsyncStream<Line>.Continuation] = [:]
    }

    private static let subscribers = OSAllocatedUnfairLock(initialState: Subscribers())

    /// Every `_BLE_IO` line that is logged from this call on, by any link in
    /// the process, in the order of the calls to `log`. The stream holds each
    /// line until it is read and drops none, so a reader that stops reading
    /// must cancel its task, which ends the stream.
    public static func lines() -> AsyncStream<Line> {
        let (stream, continuation) = AsyncStream.makeStream(of: Line.self)
        let id = subscribers.withLock { state in
            state.next += 1
            state.continuations[state.next] = continuation
            return state.next
        }
        continuation.onTermination = { _ in
            subscribers.withLock { $0.continuations[id] = nil }
        }
        return stream
    }

    /// Writes one `_BLE_IO` line to the unified log and yields it to the
    /// streams of `lines()`. The time is taken with the lock held, because a
    /// read and a write are logged from different tasks, and the lines of a
    /// stream are then in the order of their times.
    static func log(_ text: String) {
        logger.info("\(text, privacy: .public)")
        subscribers.withLock { state in
            guard !state.continuations.isEmpty else { return }
            let line = Line(time: Date(), text: text)
            for continuation in state.continuations.values {
                continuation.yield(line)
            }
        }
    }

    public static func message(_ direction: String, type: UInt8, bytes: Data) -> String {
        "\(prefix) message \(direction) type=\(hex2(type)) len=\(bytes.count) hex=\(hex(bytes))"
    }

    public static func segment(_ direction: String, seq: Int, flags: UInt8, bytes: Data) -> String {
        "\(prefix) segment \(direction) seq=\(seq) flags=\(formatFlags(flags)) len=\(bytes.count) hex=\(hex(bytes))"
    }

    /// A request or a response as it is before sealing or after opening: the
    /// encoded `Link_Request` or `Link_Response`, with any fields of the
    /// application behind it. `SecureLink` logs this line only when
    /// `BlueConnectOptions.logPlaintext` is set.
    public static func plain(_ direction: String, bytes: Data) -> String {
        "\(prefix) plain \(direction) len=\(bytes.count) hex=\(hex(bytes))"
    }

    public static func formatFlags(_ flags: UInt8) -> String {
        var parts: [String] = []
        if flags & SegmentHeader.start != 0 { parts.append("start") }
        if flags & SegmentHeader.end != 0 { parts.append("end") }
        if flags & SegmentHeader.abort != 0 { parts.append("abort") }
        return parts.isEmpty ? "none" : parts.joined(separator: "+")
    }

    /// Uppercase hex with no separators, as `Convert.ToHexString` produces.
    public static func hex(_ bytes: Data) -> String {
        bytes.map { hex2($0) }.joined()
    }

    private static let digits = Array("0123456789ABCDEF")

    private static func hex2(_ byte: UInt8) -> String {
        String([digits[Int(byte >> 4)], digits[Int(byte & 0x0F)]])
    }
}
