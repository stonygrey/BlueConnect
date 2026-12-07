// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation

/// Runs one command at a time against the selected device. A command uses the
/// session the user opened on the device's page when there is one. Otherwise
/// it looks the device up in the scan list, opens its own connection, runs,
/// disconnects, and releases the peripheral.
@MainActor
@Observable
final class CommandRunner {
    private let scanner: any BleScanner
    private let options: SessionOptions
    private let registrations: Registrations
    private let selectedDevice: SelectedDevice
    private let deviceSession: DeviceSession
    private let toasts: Toasts

    private(set) var isBusy = false
    /// The registration card's result line.
    private(set) var registerResult: [Tier: String] = [:]

    init(
        scanner: any BleScanner, options: SessionOptions, registrations: Registrations, selectedDevice: SelectedDevice,
        deviceSession: DeviceSession, toasts: Toasts
    ) {
        self.scanner = scanner
        self.options = options
        self.registrations = registrations
        self.selectedDevice = selectedDevice
        self.deviceSession = deviceSession
        self.toasts = toasts
    }

    /// Find the selected device, connect, run `body`, and close the session, which disconnects.
    private func session<T: Sendable>(
        security: LinkSecurity, _ body: @Sendable (SecurePeripheral) async throws -> T
    ) async throws -> T {
        let device = try await selectedDevice.find()
        let peripheral = try scanner.createPeripheral(device)
        let secure = SecurePeripheral(peripheral: peripheral, options: options.current, security: security)
        do {
            try await peripheral.connect()
            let result = try await body(secure)
            await secure.close()
            return result
        } catch {
            await secure.close()
            throw error
        }
    }

    /// A command on the open session, or on a session of the app's registration
    /// with the selected device in the tier. A failure becomes an error toast with the message, and
    /// nil is returned.
    func run<T: Sendable>(tier: Tier, _ body: @Sendable (SecurePeripheral) async throws -> T) async -> T? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            if let open = deviceSession.peripheral(for: selectedDevice.id) {
                // A session has one tier, and the device checks each command
                // against it.
                guard deviceSession.tier == tier else {
                    throw BlueConnectError.invalidOperation(
                        "The open session is \(deviceSession.tier?.rawValue ?? "") privilege. Disconnect to run a \(tier.rawValue) privilege command.")
                }
                return try await body(open)
            }
            return try await session(security: registrations.security(for: selectedDevice.id, tier: tier), body)
        } catch {
            appLogger.warning("Command failed against '\(self.selectedDevice.name ?? "", privacy: .public)': \(describe(error), privacy: .public)")
            toasts.error(describe(error))
            return nil
        }
    }

    /// Runs `body` with the runner marked busy, for work that opens its own
    /// sessions. A failure becomes an error toast.
    func exclusive(_ body: @MainActor () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await body()
        } catch {
            appLogger.warning("Failed against '\(self.selectedDevice.name ?? "", privacy: .public)': \(describe(error), privacy: .public)")
            toasts.error(describe(error))
        }
    }

    /// The ceremony: an XX session that accepts any device key, then `Register`,
    /// then the button on the board. On Ack the device key is pinned for the
    /// tier and the selection moves to the device id.
    func register(tier: Tier) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let button = DeviceModels.confirmButton(tier)
        registerResult[tier] = "Press \(button) on the device to confirm…"
        // Registration needs its own connection, and the device accepts one.
        await deviceSession.close()
        do {
            let device = try await selectedDevice.find()
            let key = try await session(security: registrations.registrationSecurity(for: tier)) {
                // The marker a hardware test watches for to confirm over USB.
                appLogger.info("ZAFFRE-REGISTER: armed \(tier.rawValue, privacy: .public)")
                return try await $0.register(tier.privilege)
            }
            let id = registrations.record(tier: tier, deviceKey: key, deviceName: advertisedName(device))
            selectedDevice.select(id: id, name: device.localName)
            registerResult[tier] = ""
        } catch let error as CommandError where error.status == .unauthenticated {
            registerResult[tier] = error.detail.map { "Registration not confirmed: \($0)" }
                ?? "Registration not confirmed. Press \(button) on the device and try again."
        } catch {
            registerResult[tier] = ""
            toasts.error(describe(error))
        }
    }

    /// The name to store for a device: the name it advertised, or nil when
    /// it advertised none, which leaves the name the app already has.
    private func advertisedName(_ device: Advertisement) -> String? {
        device.localName == BlueConnectConstants.anonymousDeviceName ? nil : device.localName
    }

    /// A scanned credential for the tier's card. An `SGNE1` card enrolls the
    /// low tier over the air. An `SGNK1` credential is installed with no
    /// traffic. Anything else is refused. The device the credential names
    /// becomes the selected device.
    func provision(tier: Tier, text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            toasts.error("Paste the SGNK1 payload first.")
            return
        }
        if let enrollment = NoiseEnrollmentPayload.parse(trimmed) {
            guard tier == .low else {
                toasts.warning("An enrollment QR enrolls the low tier. Scan it on the low card.")
                return
            }
            await enroll(enrollment)
            return
        }
        guard let credential = NoiseQrPayload.parse(trimmed) else {
            toasts.error("That is not a BlueConnect Noise credential (SGNK1) or enrollment (SGNE1) payload.")
            return
        }
        let payloadTier: Tier = credential.tier == .high ? .high : .low
        guard payloadTier == tier else {
            toasts.warning("That QR is the \(payloadTier.rawValue) Noise credential. Scan it on the \(payloadTier.rawValue) card.")
            return
        }
        do {
            // The key is checked before it is stored.
            _ = try LinkIdentity(privateKey: credential.appPrivateKey)
            let id = registrations.record(
                tier: tier, deviceKey: credential.devicePublicKey, deviceName: credential.deviceName,
                origin: .provisioned, identity: credential.appPrivateKey)
            selectedDevice.select(id: id, name: BlueConnectConstants.displayName(credential.deviceName))
        } catch {
            toasts.error(describe(error))
        }
    }

    /// One IK session as the enrollment key, with the device key from the
    /// card pinned, carrying `Enroll` with the low identity's public key. The
    /// enrollment key is used for this call and never stored.
    private func enroll(_ card: NoiseEnrollmentPayload) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await deviceSession.close()
        do {
            let device = try await selectedDevice.find()
            let enrollmentIdentity = try LinkIdentity(privateKey: card.enrollmentPrivateKey)
            let security = LinkSecurity(identity: enrollmentIdentity, pinnedPeerKey: card.devicePublicKey)
            let lowPublicKey = registrations.publicKey(.low)
            try await session(security: security) { try await $0.enroll(clientPublicKey: lowPublicKey) }
            let id = registrations.record(
                tier: .low, deviceKey: card.devicePublicKey, deviceName: card.deviceName ?? advertisedName(device),
                origin: .enrolled)
            selectedDevice.select(id: id, name: device.localName)
        } catch {
            appLogger.warning("Enrollment failed against '\(self.selectedDevice.name ?? "", privacy: .public)': \(describe(error), privacy: .public)")
            toasts.error(describe(error))
        }
    }

    /// Sends `Unregister` on the pinned session, then deletes the local registration
    /// even if the call failed. The board can be cleared by its button or over
    /// USB, and a registration the device no longer holds would block the next
    /// session. Unregister is complete when the app's record is cleared, because
    /// the app then holds no key for the tier. A failed call shows a warning
    /// toast, which reports only that the device's slot was not cleared.
    func unregister(tier: Tier) async {
        guard !isBusy else { return }
        guard let id = selectedDevice.id, registrations.registration(id, tier) != nil else {
            toasts.error("Not registered.")
            return
        }
        isBusy = true
        defer { isBusy = false }
        await deviceSession.close()
        do {
            try await session(security: registrations.security(for: id, tier: tier)) { try await $0.unregister() }
        } catch is CancellationError {
            return
        } catch {
            appLogger.warning("Device-side unregister (\(tier.logName, privacy: .public)) failed; clearing the local registration anyway: \(describe(error), privacy: .public)")
            toasts.warning("Unregistered. Device not reached.")
        }
        registrations.clear(deviceId: id, tier: tier)
        registerResult[tier] = ""
    }
}

extension CommandRunner {
    /// The tier Connect uses: high when the app is registered in it, and low
    /// otherwise.
    private var connectTier: Tier? {
        let registered = selectedDevice.registered
        return registered?.high != nil ? .high : registered?.low != nil ? .low : nil
    }

    /// Opens the session that commands then use. A failure becomes an error
    /// toast.
    func connect() async {
        guard let tier = connectTier else {
            toasts.error("Not registered.")
            return
        }
        await exclusive { try await deviceSession.open(tier: tier) }
    }

    func disconnect() async {
        await exclusive { await deviceSession.close() }
    }
}
