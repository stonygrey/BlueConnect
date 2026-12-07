// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// The link log: the most recent `_BLE_IO` lines of `IoLog.lines()`, kept
/// in memory while the switch is on. The lines are those of every session,
/// with any device. Each line is kept as the text of one line of a log file:
/// the time, a space, the line, and a line feed. `zaffre trace` reads a file
/// of such lines.
///
/// It writes no file, and what it holds is gone when the app ends. The
/// switch and the size are stored in `UserDefaults` and read when the app
/// starts. With nothing stored, the switch is on and the size is 8 MB.
@MainActor
@Observable
final class LinkLog {
    /// The sizes that the Size list offers. The raw value is the size in
    /// megabytes, which is the value stored in `UserDefaults`.
    enum Capacity: Int, CaseIterable, Identifiable, Sendable {
        case mb2 = 2
        case mb4 = 4
        case mb8 = 8
        case mb16 = 16
        case mb32 = 32

        var id: Int { rawValue }

        var bytes: Int { rawValue << 20 }

        /// The size as the Size list shows it, for example "8 MB".
        var title: String { "\(rawValue) MB" }
    }

    static let enabledKey = "zaffre.linklog.enabled"
    static let capacityKey = "zaffre.linklog.capacity"

    private(set) var isEnabled = false
    private(set) var capacity: Capacity
    private var buffer: LinkLogBuffer
    private let options: SessionOptions
    private let defaults: UserDefaults
    /// The task that reads `IoLog.lines()`, which is nil while the switch is
    /// off.
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(options: SessionOptions, defaults: UserDefaults = .standard) {
        self.options = options
        self.defaults = defaults
        // A build with other sizes may have stored a value that is not a
        // `Capacity`. The size is then 8 MB.
        let capacity = Capacity(rawValue: defaults.integer(forKey: Self.capacityKey)) ?? .mb8
        self.capacity = capacity
        buffer = LinkLogBuffer(capacity: capacity.bytes)
        apply(enabled: defaults.object(forKey: Self.enabledKey) as? Bool ?? true)
    }

    deinit {
        reading?.cancel()
    }

    /// The length of the text that `export` returns, in bytes.
    var used: Int { buffer.used }

    /// The number of lines in the text that `export` returns.
    var lineCount: Int { buffer.count }

    /// Turns the log on or off. While it is on, `SessionOptions.current` has
    /// `logPlaintext` set, so that the lines include each request and
    /// response as plaintext, and while it is off the flag is clear. A
    /// session that is open when the switch changes keeps the setting it was
    /// created with. Turning the log off keeps the lines it holds.
    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        defaults.set(enabled, forKey: Self.enabledKey)
        apply(enabled: enabled)
    }

    /// Sets the size. A size below what is held drops the oldest lines until
    /// the rest fits.
    func setCapacity(_ capacity: Capacity) {
        guard capacity != self.capacity else { return }
        defaults.set(capacity.rawValue, forKey: Self.capacityKey)
        self.capacity = capacity
        buffer.capacity = capacity.bytes
    }

    /// Drops every line.
    func clear() {
        buffer.removeAll()
    }

    /// The text of every line held, oldest first.
    func export() -> Data {
        buffer.text
    }

    /// Keeps one line. `IoLog.lines()` is read on the main actor, so a line
    /// that was logged before the switch was turned off can arrive after it,
    /// and is not kept.
    func take(_ line: IoLog.Line) {
        guard isEnabled else { return }
        buffer.append(Data("\(Self.timeText(line.time)) \(line.text)\n".utf8))
    }

    private func apply(enabled: Bool) {
        isEnabled = enabled
        options.current.logPlaintext = enabled
        reading?.cancel()
        reading = nil
        guard enabled else { return }
        // The stream is made here and not in the task, so that it holds the
        // lines of a session that starts before the task first runs.
        let lines = IoLog.lines()
        reading = Task { [weak self] in
            for await line in lines {
                // A cancelled task still reads the lines the stream held
                // when it was cancelled. They belong to a time when the
                // switch was off, or to a stream that a later one replaced.
                guard !Task.isCancelled else { return }
                self?.take(line)
            }
        }
    }
}

extension LinkLog {
    /// The time in front of a line of the file, in the one form that
    /// `zaffre trace` reads: local time with seven decimal places of a
    /// second and the offset from UTC, for example
    /// `2026-11-30T17:02:11.1081230-08:00`.
    nonisolated static func timeText(_ time: Date, in zone: TimeZone = .current) -> String {
        let parts = components(time, in: zone)
        let offset = zone.secondsFromGMT(for: time) / 60
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%07d%@%02d:%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0,
            min((parts.nanosecond ?? 0) / 100, 9_999_999), offset < 0 ? "-" : "+", abs(offset) / 60, abs(offset) % 60)
    }

    /// The name of an exported file, from the local time of the export, for
    /// example `zaffre-link-20261201-141503.log`.
    nonisolated static func fileName(at time: Date, in zone: TimeZone = .current) -> String {
        let parts = components(time, in: zone)
        return String(
            format: "zaffre-link-%04d%02d%02d-%02d%02d%02d.log",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// The line under the switch, for example "1.2 MB of 8 MB used, 7,412
    /// lines". The amount held is in kilobytes below 1 MB, and in megabytes
    /// with one decimal place from there.
    nonisolated static func usage(used: Int, capacity: Capacity, lines: Int, locale: Locale = .current) -> String {
        let megabyte = 1 << 20
        let held =
            used < megabyte
            ? "\((Double(used) / 1024).formatted(.number.precision(.fractionLength(0)).locale(locale))) KB"
            : "\((Double(used) / Double(megabyte)).formatted(.number.precision(.fractionLength(1)).locale(locale))) MB"
        return "\(held) of \(capacity.title) used, \(lines.formatted(.number.locale(locale))) \(lines == 1 ? "line" : "lines")"
    }

    private nonisolated static func components(_ time: Date, in zone: TimeZone) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: time)
    }
}

/// The file that the Export button shares. The share sheet asks for it when
/// it opens, and the file is written then, so its name and its lines are
/// those of that moment. The file is the only one in a directory of its own
/// under the temporary directory, and an export deletes the file of the
/// export before it.
struct LinkLogFile: Transferable {
    let log: LinkLog

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .log) { file in
            let directory = FileManager.default.temporaryDirectory.appending(path: "link-log", directoryHint: .isDirectory)
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: LinkLog.fileName(at: Date()))
            try await file.log.export().write(to: url)
            return SentTransferredFile(url)
        }
    }
}
