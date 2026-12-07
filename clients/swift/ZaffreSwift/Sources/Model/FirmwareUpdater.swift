// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
@preconcurrency import iOSMcuManagerLibrary

/// A firmware image the user chose: the file's name, its bytes, and the hash
/// and version in its MCUboot header.
struct FirmwareImage {
    let name: String
    let data: Data
    let hash: Data
    let version: String
}

/// Updates the selected device's firmware. Nordic's `FirmwareUpgradeManager`
/// runs the sequence: it uploads the image to the second slot, marks it for
/// one trial start, resets the device, and confirms the image once the device
/// answers again. Its frames go through `NoiseMcuMgrTransport`, so each one is
/// a command on a high privilege Noise session.
///
/// The confirm is sent on a session opened with the new firmware. If the new
/// firmware cannot open that session, no confirm is sent, and the device goes
/// back to the previous image.
@MainActor
@Observable
final class FirmwareUpdater {
    private let sessions: McuMgrSessions
    private let commands: CommandRunner
    private let toasts: Toasts

    /// The version the device reported; nil before it has been read.
    private(set) var deviceVersion: String?
    private(set) var image: FirmwareImage?
    private(set) var isRunning = false
    /// Upload progress from 0 to 1; nil outside the upload.
    private(set) var progress: Double?
    /// The line under the progress bar: the step, the result, or the failure.
    private(set) var status = ""
    /// The number of updates that have ended, in any way.
    private(set) var finishedUpdates = 0

    private var manager: FirmwareUpgradeManager?
    /// True when the library reported that the update sequence completed.
    private var completed = false
    private var finished: CheckedContinuation<Void, Never>?

    init(sessions: McuMgrSessions, commands: CommandRunner, toasts: Toasts) {
        self.sessions = sessions
        self.commands = commands
        self.toasts = toasts
    }

    /// Reads the MCUboot header of a chosen file. A file that is not a signed
    /// image is refused.
    func choose(name: String, data: Data) {
        do {
            let parsed = try McuMgrImage(data: data)
            let v = parsed.header.version
            image = FirmwareImage(
                name: name, data: data, hash: parsed.hash, version: "\(v.major).\(v.minor).\(v.revision)")
            status = ""
        } catch {
            image = nil
            status = "\(name) is not a signed firmware image."
        }
    }

    /// Reads the version of the image the device is running.
    func readVersion() async {
        await commands.exclusive { [self] in
            let transport = sessions.transport()
            defer { transport.close() }
            deviceVersion = try await running(transport).version
        }
    }

    /// The version and hash of the image the device is running.
    ///
    /// The library's async form of the list call runs off the main actor,
    /// where the transport must not be called, so the callback form is used.
    private func running(_ transport: NoiseMcuMgrTransport) async throws -> (version: String?, hash: Data) {
        let manager = ImageManager(transport: transport)
        return try await withCheckedThrowingContinuation { (reply: CheckedContinuation<(version: String?, hash: Data), any Error>) in
            manager.list { [manager] response, error in
                _ = manager
                if let error {
                    reply.resume(throwing: error)
                } else {
                    let active = response?.images?.first { $0.active }
                    reply.resume(returning: (active?.version, Data(active?.hash ?? [])))
                }
            }
        }
    }

    func start() async {
        guard let image else { return }
        // The update card keeps a failure as its status. It is also shown as
        // a toast, as every failure of the device is.
        defer {
            if status.hasPrefix("Failed") {
                toasts.error(status)
            }
        }
        await commands.exclusive { [self] in
            // After a reset the device takes time to exchange its image
            // slots and start advertising, so the transport looks for it
            // until `reappear` has passed.
            let transport = sessions.transport(reappear: Self.reappear)
            let manager = FirmwareUpgradeManager(transport: transport, delegate: self)
            self.manager = manager
            defer {
                isRunning = false
                progress = nil
                self.manager = nil
                finishedUpdates += 1
                transport.close()
            }
            isRunning = true
            progress = nil
            status = "Starting"
            completed = false
            var configuration = FirmwareUpgradeConfiguration()
            configuration.upgradeMode = .testAndConfirm
            await withCheckedContinuation { continuation in
                finished = continuation
                manager.start(
                    images: [ImageManager.Image(image: 0, hash: image.hash, data: image.data)], using: configuration)
            }
            guard completed else { return }
            // The library reports completion when MCUboot has refused the
            // image and started the previous one, so the running image is
            // compared with the one sent.
            status = "Checking the running image"
            let now = try await running(transport)
            deviceVersion = now.version
            status = now.hash == image.hash
                ? "Updated to \(image.version)"
                : "Failed: the device did not install the image. It is running \(now.version ?? "an unknown version")."
        }
    }

    func cancel() {
        manager?.cancel()
    }

    private func finish(_ result: String) {
        status = result
        finished?.resume()
        finished = nil
    }

    private static let reappear: Duration = .seconds(90)
}

extension FirmwareUpdater: @preconcurrency FirmwareUpgradeDelegate {
    func upgradeDidStart(controller: any FirmwareUpgradeController) {}

    func upgradeStateDidChange(from previousState: FirmwareUpgradeState, to newState: FirmwareUpgradeState) {
        switch newState {
        case .requestMcuMgrParameters, .bootloaderInfo, .validate:
            status = "Checking the device"
        case .upload:
            status = "Uploading"
            progress = 0
            return
        case .test:
            status = "Marking the image for a trial start"
        case .reset:
            status = "Restarting"
        case .confirm:
            status = "Confirming"
        default:
            return
        }
        progress = nil
    }

    func upgradeDidComplete() {
        completed = true
        finish("")
    }

    func upgradeDidFail(inState state: FirmwareUpgradeState, with error: any Error) {
        // The library's errors describe themselves through LocalizedError.
        let reason = error is BlueConnectError || error is CommandError ? describe(error) : error.localizedDescription
        appLogger.warning("Firmware update failed in \(state.description, privacy: .public): \(reason, privacy: .public)")
        finish("Failed: \(reason)")
    }

    func upgradeDidCancel(state: FirmwareUpgradeState) {
        finish("Canceled")
    }

    func uploadProgressDidChange(bytesSent: Int, imageSize: Int, timestamp: Date) {
        let fraction = Double(bytesSent) / Double(imageSize)
        progress = fraction
        status = "Uploading \(Int(fraction * 100))%"
    }
}
