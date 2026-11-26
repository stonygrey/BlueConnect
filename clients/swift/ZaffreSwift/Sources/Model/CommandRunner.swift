// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation

/// Runs one Verdigris command at a time against the selected device: each
/// command looks the device up in the scan list, opens its own connection,
/// runs, disconnects, and releases the peripheral.
@MainActor
@Observable
final class CommandRunner {
    private let scanner: any BleScanner
    private let options: BlueConnectOptions
    private let pairings: Pairings
    private let selectedDevice: SelectedDevice
    private let toasts: Toasts

    private(set) var isBusy = false
    /// LED 1 as last reported by the device, per tier page; nil until read.
    private(set) var ledOn: [Tier: Bool] = [:]
    /// The pairing card's result line.
    private(set) var pairResult: [Tier: String] = [:]

    init(
        scanner: any BleScanner, options: BlueConnectOptions, pairings: Pairings, selectedDevice: SelectedDevice,
        toasts: Toasts
    ) {
        self.scanner = scanner
        self.options = options
        self.pairings = pairings
        self.selectedDevice = selectedDevice
        self.toasts = toasts
    }

    /// Find the selected device, connect, run `body`, disconnect, close. The
    /// connection is never kept between commands.
    private func session<T: Sendable>(
        security: LinkSecurity, _ body: @Sendable (VerdigrisPeripheral) async throws -> T
    ) async throws -> T {
        let device = try await selectedDevice.find()
        let peripheral = try scanner.createPeripheral(device)
        let verdigris = VerdigrisPeripheral(peripheral: peripheral, options: options, security: security)
        do {
            try await peripheral.connect()
            let result = try await body(verdigris)
            try await peripheral.disconnect()
            await verdigris.close()
            return result
        } catch {
            await verdigris.close()
            throw error
        }
    }

    /// A command on the session of the app's pairing with the selected device
    /// in the tier. A failure becomes an error toast with the message, and
    /// nil is returned.
    func run<T: Sendable>(tier: Tier, _ body: @Sendable (VerdigrisPeripheral) async throws -> T) async -> T? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            return try await session(security: pairings.security(for: selectedDevice.id, tier: tier), body)
        } catch {
            appLogger.warning("Verdigris command failed against '\(self.selectedDevice.name ?? "", privacy: .public)': \(describe(error), privacy: .public)")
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

    func readLed(tier: Tier) async {
        if let on = await run(tier: tier, { try await $0.getLed() }) {
            ledOn[tier] = on
        }
    }

    /// Tap on the LED: read it when unknown, otherwise switch it.
    func tapLed(tier: Tier) async {
        guard let current = ledOn[tier] else {
            await readLed(tier: tier)
            return
        }
        if let on = await run(tier: tier, { try await $0.setLed(!current) }) {
            ledOn[tier] = on
        }
    }

    /// The ceremony: an XX session that accepts any device key, then `Pair`,
    /// then the button on the board. On Ack the device key is pinned for the
    /// tier and the selection moves to the device id.
    func pair(tier: Tier) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        pairResult[tier] = "Press \(tier.button) on the device to confirm…"
        do {
            let device = try await selectedDevice.find()
            let key = try await session(security: pairings.pairingSecurity(for: tier)) {
                // The marker a hardware test watches for to confirm over USB.
                appLogger.info("ZAFFRE-PAIR: armed \(tier.rawValue, privacy: .public)")
                return try await $0.pair(tier.privilege)
            }
            let id = pairings.record(tier: tier, deviceKey: key, deviceName: advertisedName(device))
            selectedDevice.select(id: id, name: device.localName)
            pairResult[tier] = ""
        } catch let error as VerdigrisError where error.status == .unauthenticated {
            pairResult[tier] = error.detail.map { "Pairing not confirmed: \($0)" }
                ?? "Pairing not confirmed. Press \(tier.button) on the device and try again."
        } catch {
            pairResult[tier] = ""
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
            let id = pairings.record(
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
        do {
            let device = try await selectedDevice.find()
            let enrollmentIdentity = try LinkIdentity(privateKey: card.enrollmentPrivateKey)
            let security = LinkSecurity(identity: enrollmentIdentity, pinnedPeerKey: card.devicePublicKey)
            let lowPublicKey = pairings.publicKey(.low)
            try await session(security: security) { try await $0.enroll(clientPublicKey: lowPublicKey) }
            let id = pairings.record(
                tier: .low, deviceKey: card.devicePublicKey, deviceName: card.deviceName ?? advertisedName(device),
                origin: .enrolled)
            selectedDevice.select(id: id, name: device.localName)
        } catch {
            appLogger.warning("Enrollment failed against '\(self.selectedDevice.name ?? "", privacy: .public)': \(describe(error), privacy: .public)")
            toasts.error(describe(error))
        }
    }

    /// Sends `Unpair` on the pinned session, then deletes the local pairing
    /// even if the call failed. The board can be cleared by its button or over
    /// USB, and a pairing the device no longer holds would block the next
    /// session.
    func unpair(tier: Tier) async {
        guard !isBusy else { return }
        guard let id = selectedDevice.id, pairings.pairing(id, tier) != nil else {
            toasts.error("Not paired.")
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            try await session(security: pairings.security(for: id, tier: tier)) { try await $0.unpair() }
        } catch is CancellationError {
            return
        } catch {
            appLogger.warning("Device-side unpair (\(tier.logName, privacy: .public)) failed; clearing the local pairing anyway: \(describe(error), privacy: .public)")
        }
        pairings.clear(deviceId: id, tier: tier)
        pairResult[tier] = ""
    }
}
