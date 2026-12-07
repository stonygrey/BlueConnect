// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation

/// The soak test: connect, send MCUmgr's os echo, and disconnect, repeatedly,
/// against the selected device, with counts, connect times, and one
/// `SoakSample` for each finished cycle. The device runs the `McuMgr` command
/// only in the high tier, so the loop needs the high-tier registration. Each cycle
/// looks the device up again, so the loop continues across address changes. Starting the loop closes the session the
/// user opened on the device's page, because each cycle makes its own
/// connection.
@MainActor
@Observable
final class SoakLoop {
    private let scanner: any BleScanner
    private let options: SessionOptions
    private let registrations: Registrations
    private let selectedDevice: SelectedDevice
    private let deviceSession: DeviceSession
    private let toasts: Toasts

    private(set) var isRunning = false
    private(set) var deviceName = ""
    private(set) var tests = 0
    private(set) var connectionFailures = 0
    private(set) var commandFailures = 0
    /// The connect times of the cycles of the run that connected.
    private(set) var connectTimes = ConnectTimes()
    private(set) var started: Date?
    private(set) var elapsed: Duration = .zero
    /// The finished cycles of the run, oldest first. The soak page draws its
    /// graphs from them and `SoakCsv` writes them to a file. They stay after
    /// the run ends, and `start` empties the list. The list is not capped: a
    /// run of a week at one cycle every 4 seconds has about 150,000 samples,
    /// which is under 8 MB.
    private(set) var samples: [SoakSample] = []
    private var task: Task<Void, Never>?
    private var ticker: Task<Void, Never>?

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

    func start() async {
        guard registrations.registration(selectedDevice.id, .high) != nil else {
            toasts.error("The soak test needs the high tier registration.")
            return
        }
        await stop()
        await deviceSession.close()
        tests = 0
        connectionFailures = 0
        commandFailures = 0
        connectTimes = ConnectTimes()
        deviceName = selectedDevice.name ?? ""
        started = Date()
        elapsed = .zero
        samples = []
        isRunning = true
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
        task = Task { await self.loop() }
    }

    func stop() async {
        task?.cancel()
        ticker?.cancel()
        await task?.value
        task = nil
        ticker = nil
        isRunning = false
    }

    private func tick() {
        if let started {
            elapsed = .seconds(Date().timeIntervalSince(started))
        }
    }

    private func loop() async {
        let clock = ContinuousClock()
        while !Task.isCancelled {
            let security = registrations.security(for: selectedDevice.id, tier: .high)
            let cycleStarted = Date()
            var connectTime: Duration?
            // Set once, when the cycle has an outcome. A cycle that Stop
            // cancels leaves the loop before then, and gets no sample.
            let result: SoakResult
            do {
                let device = try await selectedDevice.find()
                let peripheral = try scanner.createPeripheral(device)
                let secure = SecurePeripheral(peripheral: peripheral, options: options.current, security: security)
                let before = clock.now
                do {
                    try await peripheral.connect()
                    let connected = clock.now - before
                    connectTime = connected
                    connectTimes.record(connected.seconds * 1000)
                    do {
                        try await echo(secure)
                        result = .passed
                    } catch is CancellationError {
                        await secure.close()
                        break
                    } catch {
                        commandFailures += 1
                        result = .commandFailed
                    }
                } catch is CancellationError {
                    await secure.close()
                    break
                } catch {
                    connectionFailures += 1
                    result = .connectionFailed
                }
                await secure.close()
            } catch {
                // `find` does not throw `CancellationError`. When Stop
                // cancels its wait for an advertisement, it throws the error
                // of a device that is not advertising.
                if Task.isCancelled {
                    break
                }
                connectionFailures += 1
                result = .connectionFailed
            }
            samples.append(
                SoakSample(cycle: samples.count + 1, started: cycleStarted, connectTime: connectTime, result: result))
            tests += 1
            tick()
            let delay = Int.random(in: Int(options.current.minCycleDelay.seconds)...Int(options.current.maxCycleDelay.seconds))
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                break
            }
        }
        isRunning = false
    }

    /// Sends MCUmgr's os echo through the cycle's session and compares the
    /// reply with the text sent. The echo carries a CBOR text string, so the
    /// text is printable ASCII, and its 1536 characters span several
    /// segments. The transport's `held` is the cycle's session, so the
    /// transport opens no session of its own.
    private func echo(_ secure: SecurePeripheral) async throws {
        let text = String((0..<1536).map { _ in Character(Unicode.Scalar(UInt8.random(in: 0x20...0x7E))) })
        let transport = NoiseMcuMgrTransport(held: { secure }) {
            throw BlueConnectError.invalidOperation("The soak cycle's session is closed.")
        }
        defer { transport.close() }
        let reply = try await McuMgrCommands.echo(text, transport: transport)
        if reply != text {
            throw BlueConnectError.transport("The echoed text does not match the text sent.")
        }
    }
}
