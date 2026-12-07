// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation

/// The device selected in the device list, which every page works with.
///
/// The scanner keeps a registered device under one id, so a registered selection
/// survives address changes and is restored when the app next starts. A device
/// the app is not registered with gets a new id after each address change.
@MainActor
@Observable
final class SelectedDevice {
    private let scanner: any BleScanner
    private let registrations: Registrations
    /// The scanner's id for the selected device; nil when none is selected.
    private(set) var id: String? {
        didSet {
            if id != oldValue {
                changed?()
            }
        }
    }
    /// Called when another device, or none, becomes the selected device.
    @ObservationIgnored var changed: (@MainActor () -> Void)?
    /// The name the device advertised when it was selected.
    private var advertisedName = ""
    /// The model code of the selected device's latest advertisement; 0 when
    /// none has been received. `DeviceModels` gives the code its meaning.
    private(set) var model = 0

    /// How recently a device must have advertised to be connected to without
    /// waiting for it to advertise again, and how long that wait is.
    private static let seenWithin: TimeInterval = 5
    private static let findTimeout: Duration = .seconds(5)

    init(scanner: any BleScanner, registrations: Registrations) {
        self.scanner = scanner
        self.registrations = registrations
        if let registered = registrations.device(registrations.selectedId) {
            id = registered.id
        }
    }

    /// The app's record of the selected device; nil when the app is not
    /// registered with it.
    var registered: RegisteredDevice? { registrations.device(id) }

    /// The name to show; nil when no device is selected. A registered device
    /// shows the name it advertised when it was registered.
    var name: String? {
        id == nil ? nil : registered?.displayName ?? advertisedName
    }

    /// Selects a device by the id the scanner lists it under.
    func select(id: String, name: String) {
        self.id = id
        advertisedName = name
        model = scanner.current(id)?.model ?? 0
        if registrations.device(id) != nil {
            registrations.selectedId = id
        }
    }

    /// Returns the selected device's latest advertisement, to connect to.
    /// Throws when nothing is selected, or when the device is not
    /// advertising.
    ///
    /// A registered device is found by its id, which the scanner works out from
    /// its tokens. An unregistered device that was selected by a name with a
    /// serial number is also found by that name, because its id is its
    /// address, and the address changes when registration mode starts or ends.
    func find() async throws -> Advertisement {
        guard let id else {
            throw BlueConnectError.invalidOperation("No device is selected. Select one in the device list.")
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
        if let registered {
            throw BlueConnectError.transport(
                "\(registered.displayName) is not advertising to this app. It may be out of range, or it may have been reset. To register again, unregister on the Security page first.")
        }
        // An unregistered device has a new id after it changes address, so a
        // selection that has stopped advertising is dropped, and the user
        // selects the device again.
        let name = advertisedName
        self.id = nil
        throw BlueConnectError.transport("\(name) is no longer advertising. Select a device in the device list.")
    }

    /// Reads the model code from the scanner's entry for the selected device.
    /// The code is kept while the device is connected and not advertising.
    func refreshModel() {
        if let id, let seen = scanner.current(id), seen.model != model {
            model = seen.model
        }
    }

    /// The newest advertisement that carries the selected name, for an
    /// unregistered selection whose name has a serial number. The selection moves
    /// to its id.
    private func findByName() -> Advertisement? {
        guard registered == nil, advertisedName != BlueConnectConstants.anonymousDeviceName else { return nil }
        let found = scanner.peripherals
            .filter { $0.localName == advertisedName && Date().timeIntervalSince($0.timestamp) <= Self.seenWithin }
            .max { $0.timestamp < $1.timestamp }
        if let found {
            id = found.id
        }
        return found
    }
}
