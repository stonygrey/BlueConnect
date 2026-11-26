// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation

/// The soak loop of the Tools tab: connect, echo, and disconnect, repeatedly, against the
/// selected device, with counts and connect times. It uses the high-tier
/// pairing, or the low-tier one when there is no high. Each cycle looks the
/// device up again, so the loop continues across address changes.
@MainActor
@Observable
final class SoakLoop {
    private let scanner: any BleScanner
    private let options: BlueConnectOptions
    private let pairings: Pairings
    private let selectedDevice: SelectedDevice

    private(set) var isRunning = false
    private(set) var deviceName = ""
    private(set) var tests = 0
    private(set) var connectionFailures = 0
    private(set) var commandFailures = 0
    private(set) var minConnectMs: Double?
    private(set) var avgConnectMs: Double?
    private(set) var maxConnectMs: Double?
    private(set) var started: Date?
    private(set) var elapsed: Duration = .zero
    private var task: Task<Void, Never>?
    private var ticker: Task<Void, Never>?

    init(scanner: any BleScanner, options: BlueConnectOptions, pairings: Pairings, selectedDevice: SelectedDevice) {
        self.scanner = scanner
        self.options = options
        self.pairings = pairings
        self.selectedDevice = selectedDevice
    }

    func start() async {
        await stop()
        tests = 0
        connectionFailures = 0
        commandFailures = 0
        minConnectMs = nil
        avgConnectMs = nil
        maxConnectMs = nil
        deviceName = selectedDevice.name ?? ""
        started = Date()
        elapsed = .zero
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
            let tier: Tier = selectedDevice.paired?.high == nil && selectedDevice.paired?.low != nil ? .low : .high
            let security = pairings.security(for: selectedDevice.id, tier: tier)
            do {
                let device = try await selectedDevice.find()
                let peripheral = try scanner.createPeripheral(device)
                let verdigris = VerdigrisPeripheral(peripheral: peripheral, options: options, security: security)
                let before = clock.now
                do {
                    try await peripheral.connect()
                    recordConnect(clock.now - before)
                    do {
                        let payload = Self.randomPayload(options.isEchoVerificationEnabled ? 1536 : 16)
                        let reply = try await verdigris.echo(payload)
                        if reply != payload {
                            throw BlueConnectError.transport("Echoed payload does not match the command.")
                        }
                    } catch is CancellationError {
                        await verdigris.close()
                        break
                    } catch {
                        commandFailures += 1
                    }
                    try? await peripheral.disconnect()
                } catch is CancellationError {
                    await verdigris.close()
                    break
                } catch {
                    connectionFailures += 1
                }
                await verdigris.close()
            } catch {
                connectionFailures += 1
            }
            tests += 1
            tick()
            let delay = Int.random(in: Int(options.minCycleDelay.seconds)...Int(options.maxCycleDelay.seconds))
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                break
            }
        }
        isRunning = false
    }

    private func recordConnect(_ duration: Duration) {
        let ms = duration.seconds * 1000
        minConnectMs = min(minConnectMs ?? ms, ms)
        maxConnectMs = max(maxConnectMs ?? ms, ms)
        avgConnectMs = ((avgConnectMs ?? 0) * Double(tests) + ms) / Double(tests + 1)
    }

    private static func randomPayload(_ count: Int) -> Data {
        Data((0..<count).map { _ in UInt8.random(in: 0...255) })
    }
}
