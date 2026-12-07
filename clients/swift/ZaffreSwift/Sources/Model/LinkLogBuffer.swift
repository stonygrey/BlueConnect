// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// The lines of the link log, oldest first, within a byte budget. Each line
/// is the text of one line of the exported file, so `used` is the length of
/// the file that `text` returns, and that length is never over `capacity`.
struct LinkLogBuffer {
    /// The lines from index `first` on are held. A dropped line is replaced
    /// by empty data, and the dropped entries are removed from the array
    /// once they are more than half of it, so that dropping one line does
    /// not move every line after it.
    private var lines: [Data] = []
    private var first = 0

    /// The byte budget. Setting it below `used` drops the oldest lines until
    /// the rest fits.
    var capacity: Int {
        didSet { drop(until: capacity) }
    }

    /// The total length of the lines held, in bytes.
    private(set) var used = 0

    init(capacity: Int) {
        self.capacity = capacity
    }

    /// The number of lines held.
    var count: Int { lines.count - first }

    /// Adds `line` after dropping the oldest lines, whole, until it fits. A
    /// line longer than `capacity` is not added, because `text` would then
    /// be longer than `capacity`.
    mutating func append(_ line: Data) {
        guard line.count <= capacity else { return }
        drop(until: capacity - line.count)
        lines.append(line)
        used += line.count
    }

    mutating func removeAll() {
        lines.removeAll()
        first = 0
        used = 0
    }

    /// The lines held, joined in order.
    var text: Data {
        var text = Data(capacity: used)
        for line in lines[first...] {
            text.append(line)
        }
        return text
    }

    private mutating func drop(until limit: Int) {
        while used > limit {
            used -= lines[first].count
            lines[first] = Data()
            first += 1
        }
        if first > lines.count / 2 {
            lines.removeFirst(first)
            first = 0
        }
    }
}
