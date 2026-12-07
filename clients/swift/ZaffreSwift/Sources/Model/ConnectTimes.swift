// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// The shortest, the mean, and the longest connect time of a soak run, in
/// milliseconds. `SoakLoop` calls `record` once for each cycle that
/// connected. A cycle that failed before it connected has no connect time
/// and is not recorded, so `average` is the mean over the cycles that
/// connected and not over every cycle of the run.
struct ConnectTimes: Sendable, Equatable {
    /// How many connect times were recorded.
    private(set) var count = 0
    /// Nil until a connect time is recorded.
    private(set) var shortest: Double?
    /// Nil until a connect time is recorded.
    private(set) var longest: Double?
    private var total = 0.0

    /// The mean of the recorded connect times. Nil until one is recorded.
    var average: Double? {
        count == 0 ? nil : total / Double(count)
    }

    mutating func record(_ milliseconds: Double) {
        count += 1
        total += milliseconds
        shortest = min(shortest ?? milliseconds, milliseconds)
        longest = max(longest ?? milliseconds, milliseconds)
    }
}
