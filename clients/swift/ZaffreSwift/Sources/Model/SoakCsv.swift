// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// The samples of a soak run as a CSV file, which the soak page shares.
enum SoakCsv {
    /// The first line of the file.
    static let header = "cycle,started,connect_ms,result"

    /// One line for each sample after `header`, for example
    /// `47,2026-12-01T21:06:08.412-08:00,1640.2,passed`. The start time is
    /// the time in `timeZone` with its offset from UTC. `connect_ms` is empty
    /// for a cycle that failed before its connection was made. Neither the
    /// numbers nor the dates are written in the phone's locale, so the file
    /// is the same in every region.
    static func write(_ samples: [SoakSample], timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSxxx"

        var text = header + "\n"
        for sample in samples {
            let connectMs = sample.connectMs.map { String(format: "%.1f", $0) } ?? ""
            text += "\(sample.cycle),\(formatter.string(from: sample.started)),\(connectMs),\(name(sample.result))\n"
        }
        return text
    }

    /// The name of a file that the soak page shares, for example
    /// `zaffre-soak-20261201-210241.csv` for a run that started at 21:02:41
    /// on 1 December 2026. The data file and the image of one run differ
    /// only in `fileExtension`.
    static func fileName(started: Date, fileExtension: String, timeZone: TimeZone = .current) -> String {
        "zaffre-soak-\(SoakChart.time(started, "yyyyMMdd-HHmmss", timeZone)).\(fileExtension)"
    }

    private static func name(_ result: SoakResult) -> String {
        switch result {
        case .passed: "passed"
        case .connectionFailed: "connection_failed"
        case .commandFailed: "command_failed"
        }
    }
}
