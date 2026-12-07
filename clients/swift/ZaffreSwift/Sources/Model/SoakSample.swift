// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// How one cycle of `SoakLoop` ended.
enum SoakResult: Sendable, Equatable {
    /// The connection was made and MCUmgr's os echo returned the text it was sent.
    case passed
    /// The cycle failed before or while it connected.
    case connectionFailed
    /// The connection was made and MCUmgr's os echo failed or returned other text.
    case commandFailed
}

/// One finished cycle of `SoakLoop`. `cycle` counts from 1. `connectTime` is
/// nil for a cycle that failed before its connection was made.
struct SoakSample: Sendable, Equatable {
    let cycle: Int
    let started: Date
    let connectTime: Duration?
    let result: SoakResult

    /// `connectTime` in milliseconds, the unit of both graphs and of the CSV file.
    var connectMs: Double? {
        connectTime.map { Double($0.components.seconds) * 1000 + Double($0.components.attoseconds) / 1e15 }
    }
}
