// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation

/// The device selected on the Devices tab, which every other tab works with.
///
/// The scanner keeps a paired device under one id, so a paired selection
/// survives address changes and is restored when the app next starts. A device
/// the app is not paired with gets a new id after each address change.
@MainActor
@Observable
final class SelectedDevice {
    private let scanner: any BleScanner
    private let pairings: Pairings
    /// The scanner's id for the selected device; nil when none is selected.
    private(set) var id: String?
    /// The name the device advertised when it was selected.
    private var advertisedName = ""

    /// How recently a device must have advertised to be connected to without
    /// waiting for it to advertise again, and how long that wait is.
    private static let seenWithin: TimeInterval = 5
    private static let findTimeout: Duration = .seconds(5)

    init(scanner: any BleScanner, pairings: Pairings) {
        self.scanner = scanner
        self.pairings = pairings
        if let paired = pairings.device(pairings.selectedId) {
            id = paired.id
        }
    }

    /// The app's record of the selected device; nil when the app is not
    /// paired with it.
    var paired: PairedDevice? { pairings.device(id) }

    /// The name to show; nil when no device is selected. A paired device
    /// shows the name it advertised when it was paired.
    var name: String? {
        id == nil ? nil : paired?.displayName ?? advertisedName
    }

    /// Selects a device by the id the scanner lists it under.
    func select(id: String, name: String) {
        self.id = id
        advertisedName = name
        if pairings.device(id) != nil {
            pairings.selectedId = id
        }
    }

    /// Returns the selected device's latest advertisement, to connect to.
    /// Throws when nothing is selected, or when the device is not
    /// advertising.
    ///
    /// A paired device is found by its id, which the scanner works out from
    /// its tokens. An unpaired device that was selected by a name with a
    /// serial number is also found by that name, because its id is its
    /// address, and the address changes when pairing mode starts or ends.
    func find() async throws -> Advertisement {
        guard let id else {
            throw BlueConnectError.invalidOperation("No device is selected. Select one on the Devices tab.")
        }
        if let seen = scanner.current(id), Date().timeIntervalSince(seen.timestamp) <= Self.seenWithin {
            return seen
        }
        if let named = findByName() {
            return named
        }
        if await scanner.seenSince(id, Date(), timeout: Self.findTimeout), let seen = scanner.current(id) {
            return seen
        }
        if let named = findByName() {
            return named
        }
        if let paired {
            throw BlueConnectError.transport(
                "\(paired.displayName) is not advertising to this app. It may be out of range, or it may have been reset. To pair again, unpair on the Noise tab first.")
        }
        // An unpaired device has a new id after it changes address, so a
        // selection that has stopped advertising is dropped, and the user
        // selects the device again.
        let name = advertisedName
        self.id = nil
        throw BlueConnectError.transport("\(name) is no longer advertising. Select a device on the Devices tab.")
    }

    /// The newest advertisement that carries the selected name, for an
    /// unpaired selection whose name has a serial number. The selection moves
    /// to its id.
    private func findByName() -> Advertisement? {
        guard paired == nil, advertisedName != BlueConnectConstants.anonymousDeviceName else { return nil }
        let found = scanner.peripherals
            .filter { $0.localName == advertisedName && Date().timeIntervalSince($0.timestamp) <= Self.seenWithin }
            .max { $0.timestamp < $1.timestamp }
        if let found {
            id = found.id
        }
        return found
    }
}
