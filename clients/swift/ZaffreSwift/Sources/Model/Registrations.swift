// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
import os

/// The two privilege tiers, each with its own app identity and pin, so that
/// both can be demonstrated from a single install.
enum Tier: String, CaseIterable, Identifiable, Sendable {
    case low
    case high

    var id: String { rawValue }

    var privilege: Privilege {
        self == .low ? .low : .high
    }

    var title: String {
        self == .low ? "Low privilege" : "High privilege"
    }

    var logName: String {
        self == .low ? "Low" : "High"
    }
}

/// The source of a pin: the button ceremony, a USB-provisioned QR, or
/// enrollment.
enum CredentialOrigin: String, Sendable, Codable {
    case registered
    case provisioned
    case enrolled

    var label: String {
        switch self {
        case .registered: "Registered"
        case .provisioned: "Provisioned"
        case .enrolled: "Enrolled"
        }
    }
}

/// One tier's registration with a device, as stored.
struct TierRegistration: Codable, Sendable, Equatable {
    var origin: CredentialOrigin
    /// A private key that is this app's identity with this one device. It is
    /// set only for a provisioned credential, where the QR carried the key.
    /// Nil means the app's own identity for the tier.
    var identity: Data?
}

/// A registered device, as stored.
struct RegisteredDevice: Codable, Sendable, Equatable, Identifiable {
    /// The scanner's id for the device (`AdvertisingIdentity.deviceId`).
    let id: String
    /// The device's public key. It is the pin for both tiers.
    var key: Data
    /// The name the device advertised when it was registered.
    var name: String?
    var low: TierRegistration?
    var high: TierRegistration?

    var displayName: String { name ?? BlueConnectConstants.anonymousDeviceName }

    subscript(tier: Tier) -> TierRegistration? {
        get { tier == .low ? low : high }
        set {
            if tier == .low {
                low = newValue
            } else {
                high = newValue
            }
        }
    }
}

/// The app's registrations. The app can be registered with any number of devices, in
/// either tier or both. Its own identity for a tier is shared by all devices.
///
/// The registrations are one JSON document in the platform store. After every change
/// `Registrations` gives the scanner the token key of each registration. The keys are not
/// stored.
///
/// An endorsement of the app's own identity is optional. It is stored under
/// `zaffre.link.cert.<tier>`, and at start it is read from `noise-<tier>.cert`
/// in Application Support, as 97 bytes or as hexadecimal text.
@MainActor
@Observable
final class Registrations {
    private static let logger = Logger(subsystem: "com.stonygrey.zaffre.swift", category: "credentials")
    private static let devicesKey = "zaffre.registrations"
    private static let selectedKey = "zaffre.selected"
    private let store: any CredentialStore
    private let scanner: any BleScanner
    private var identities: [Tier: LinkIdentity] = [:]
    private(set) var devices: [RegisteredDevice] = []

    init(store: any CredentialStore, scanner: any BleScanner) {
        self.store = store
        self.scanner = scanner
        for tier in Tier.allCases {
            let identity = loadOrGenerateIdentity(tier)
            identities[tier] = identity
            importEndorsementFile(tier)
            let cert = endorsement(tier).map { "\($0.count)B" } ?? "none"
            Self.logger.info("ZAFFRE-NOISE-PUB: \(tier.logName, privacy: .public) \(IoLog.hex(identity.publicKey), privacy: .public) cert=\(cert, privacy: .public).")
        }
        if let stored = store.data(forKey: Self.devicesKey) {
            do {
                devices = try JSONDecoder().decode([RegisteredDevice].self, from: stored)
            } catch {
                Self.logger.warning("The stored registrations could not be read and are ignored.")
            }
        }
        publishIdentityKeys()
    }

    /// The id of the last selected registered device, kept between runs.
    var selectedId: String? {
        get { store.data(forKey: Self.selectedKey).flatMap { String(data: $0, encoding: .utf8) } }
        set { store.set(newValue.map { Data($0.utf8) }, forKey: Self.selectedKey) }
    }

    func device(_ id: String?) -> RegisteredDevice? {
        devices.first { $0.id == id }
    }

    func registration(_ deviceId: String?, _ tier: Tier) -> TierRegistration? {
        device(deviceId)?[tier]
    }

    /// The public key of the app's own identity for the tier.
    func publicKey(_ tier: Tier) -> Data {
        identities[tier]!.publicKey
    }

    /// The security for a normal session: IK against the pin when the app is
    /// registered with the device in the tier, and XX otherwise.
    func security(for deviceId: String?, tier: Tier) -> LinkSecurity {
        guard let device = self.device(deviceId), let registration = device[tier] else {
            return registrationSecurity(for: tier)
        }
        // An endorsement names the app's own key, so it is not sent with a
        // provisioned identity.
        return LinkSecurity(
            identity: identity(registration, tier), pinnedPeerKey: device.key,
            endorsement: registration.identity == nil ? endorsement(tier) : nil)
    }

    /// The security for the registration ceremony: XX, any device key accepted.
    func registrationSecurity(for tier: Tier) -> LinkSecurity {
        LinkSecurity(identity: identities[tier]!, pinnedPeerKey: nil, endorsement: endorsement(tier))
    }

    /// The stored endorsement of the app's own identity for the tier.
    func endorsement(_ tier: Tier) -> Data? {
        store.data(forKey: Self.certKey(tier)).flatMap { ClientEndorsement.isBlob($0, for: identities[tier]!.publicKey) ? $0 : nil }
    }

    /// Stores an endorsement of the app's own identity for the tier. Returns
    /// false, and stores nothing, when `blob` is not an endorsement of that
    /// identity's public key.
    @discardableResult
    func installEndorsement(_ blob: Data, tier: Tier) -> Bool {
        guard ClientEndorsement.isBlob(blob, for: identities[tier]!.publicKey) else { return false }
        store.set(blob, forKey: Self.certKey(tier))
        Self.logger.info("Installed endorsement for \(tier.logName, privacy: .public) (\(blob.count) B).")
        return true
    }

    /// Pins the device key for the tier: after the button ceremony (`registered`),
    /// after `Enroll` (`enrolled`), or from a QR (`provisioned`, with the QR's
    /// private key). A nil `deviceName` keeps the name the app has. Returns the
    /// device id.
    @discardableResult
    func record(
        tier: Tier, deviceKey: Data, deviceName: String?, origin: CredentialOrigin = .registered, identity: Data? = nil
    ) -> String {
        let id = AdvertisingIdentity.deviceId(deviceKey)
        var device = self.device(id) ?? RegisteredDevice(id: id, key: deviceKey)
        device.key = deviceKey
        device.name = deviceName ?? device.name
        device[tier] = TierRegistration(origin: origin, identity: identity)
        // A serial number belongs to one device for its whole life, and a
        // factory wipe gives the device a new key and so a new id. A record
        // of another id with this name is the device before a wipe, which no
        // device answers to, so it is removed.
        let serialName = device.name.flatMap { $0 == BlueConnectConstants.anonymousDeviceName ? nil : $0 }
        devices.removeAll { $0.id == id || ($0.name != nil && $0.name == serialName) }
        devices.append(device)
        save()
        Self.logger.info("\(origin.label, privacy: .public) (\(tier.logName, privacy: .public)) with '\(device.displayName, privacy: .public)' (\(id, privacy: .public)).")
        return id
    }

    /// Deletes the app's registration with the device in the tier, and the
    /// device's record when no tier is left. A provisioned identity is
    /// deleted with its registration, and scanning the QR again restores it.
    func clear(deviceId: String, tier: Tier) {
        guard var device = self.device(deviceId) else { return }
        device[tier] = nil
        devices.removeAll { $0.id == deviceId }
        if device.low != nil || device.high != nil {
            devices.append(device)
        }
        save()
    }

    private static func certKey(_ tier: Tier) -> String {
        "zaffre.link.cert.\(tier.rawValue)"
    }

    private func importEndorsementFile(_ tier: Tier) {
        let file = URL.applicationSupportDirectory.appending(path: "noise-\(tier.rawValue).cert")
        guard var blob = try? Data(contentsOf: file) else { return }
        if blob.count != ClientEndorsement.blobLength, let text = String(data: blob, encoding: .utf8) {
            blob = Self.bytes(hex: text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? blob
        }
        if !installEndorsement(blob, tier: tier) {
            Self.logger.warning("Ignoring \(file.path, privacy: .public): not an endorsement of this identity.")
        }
    }

    private static func bytes(hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    private func identity(_ registration: TierRegistration, _ tier: Tier) -> LinkIdentity {
        registration.identity.flatMap { try? LinkIdentity(privateKey: $0) } ?? identities[tier]!
    }

    private func save() {
        // Encoding an array of strings and byte strings does not fail.
        store.set(try! JSONEncoder().encode(devices), forKey: Self.devicesKey)
        publishIdentityKeys()
    }

    /// Gives the scanner one token key for each device and tier.
    private func publishIdentityKeys() {
        var keys: [IdentityKey] = []
        for device in devices {
            for tier in Tier.allCases {
                guard let registration = device[tier] else { continue }
                if let key = AdvertisingIdentity.deriveKey(identity: identity(registration, tier), peerPublicKey: device.key) {
                    keys.append(IdentityKey(deviceId: device.id, slot: tier == .low ? 0 : 1, key: key))
                }
            }
        }
        scanner.identityKeys = keys
    }

    private func loadOrGenerateIdentity(_ tier: Tier) -> LinkIdentity {
        let key = "zaffre.link.identity.\(tier.rawValue)"
        if let stored = store.data(forKey: key), let identity = try? LinkIdentity(privateKey: stored) {
            return identity
        }
        // Key generation is CryptoKit random bytes; a failure there has no
        // recovery path in an app that exists to open secure sessions.
        let identity = try! LinkIdentity.generate()
        store.set(identity.privateKey, forKey: key)
        Self.logger.info("Generated \(tier.logName, privacy: .public) app link identity \(IoLog.hex(identity.publicKey), privacy: .public).")
        return identity
    }
}
