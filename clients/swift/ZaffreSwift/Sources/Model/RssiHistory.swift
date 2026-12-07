// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// The signal strength of a device's latest advertisement at one moment.
struct RssiReading: Sendable, Equatable {
    let at: Date
    let dbm: Int
}

/// The signal strength of each scanned device over the last `window`, which
/// the device list page draws as a graph.
struct RssiHistory: Sendable, Equatable {
    /// How far back the history goes, in seconds. The graph is watched while
    /// a phone or a board is moved, and a minute shows that movement.
    static let window: TimeInterval = 60

    /// The time between readings, in seconds. A device advertises about ten
    /// times a second at the default interval of 100 ms, and the graph has
    /// room for one point a second.
    static let period: TimeInterval = 1

    /// The readings of each device by its scanner id, oldest first. A device
    /// with no reading in the window is not listed.
    private(set) var devices: [String: [RssiReading]] = [:]

    /// When the latest readings were taken.
    private(set) var taken = Date.distantPast

    /// Takes the readings of `now` and returns true. Less than `period`
    /// after the last readings it changes nothing and returns false.
    /// Otherwise each device of `heard` that advertised since the last
    /// readings gets one reading, and every reading older than `window` is
    /// dropped. A device that did not advertise gets none, so its line stops
    /// where its advertisements did.
    @discardableResult
    mutating func record(now: Date, heard: some Sequence<(id: String, dbm: Int, at: Date)>) -> Bool {
        guard now.timeIntervalSince(taken) >= Self.period else { return false }

        let cutoff = now.addingTimeInterval(-Self.window)
        var next: [String: [RssiReading]] = [:]
        for (id, readings) in devices {
            let kept = readings.filter { $0.at >= cutoff }
            if !kept.isEmpty {
                next[id] = kept
            }
        }
        for device in heard where device.at > taken {
            next[device.id, default: []].append(RssiReading(at: now, dbm: device.dbm))
        }
        devices = next
        taken = now
        return true
    }
}

/// Which devices have a coloured line in the signal strength graph, and which
/// of the `slots` colours each has. A device keeps its colour until it is
/// toggled off or its colour is taken, so the lines are not repainted when
/// another device is toggled.
struct RssiColours: Sendable, Equatable {
    /// How many colours there are.
    static let slots = 8

    /// The colour of each slot in the light theme, as 0xRRGGBB. The eight
    /// hues were checked for the common colour vision deficiencies in this
    /// order, so neither the values nor the order is changed here.
    static let light: [UInt32] = [0x257de0, 0xf47230, 0x00b894, 0xf2a600, 0xee7fac, 0x008a17, 0x6a4ce2, 0xec4647]

    /// The same hues at the lightness that the dark theme's surface needs.
    static let dark: [UInt32] = [0x338ced, 0xe76624, 0x00a888, 0xd28e05, 0xe24d8b, 0x0aac23, 0x9887ef, 0xeb6263]

    private struct Entry: Sendable, Equatable {
        let id: String
        let slot: Int
    }

    // In the order the devices were coloured.
    private var coloured: [Entry] = []

    /// The device's slot, from 0, or nil when its line is grey.
    func slot(of id: String) -> Int? {
        coloured.first { $0.id == id }?.slot
    }

    /// Removes the device's colour, or gives it the lowest slot that is
    /// free. When every slot is taken, the device that was coloured first
    /// loses its colour and this device gets that slot.
    mutating func toggle(_ id: String) {
        if let index = coloured.firstIndex(where: { $0.id == id }) {
            coloured.remove(at: index)
        } else if coloured.count == Self.slots {
            coloured.append(Entry(id: id, slot: coloured.removeFirst().slot))
        } else if let free = (0..<Self.slots).first(where: { slot in !coloured.contains { $0.slot == slot } }) {
            coloured.append(Entry(id: id, slot: free))
        }
    }
}
