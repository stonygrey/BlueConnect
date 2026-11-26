// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Flutter
import Foundation
import iOSMcuManagerLibrary

/// Runs Nordic's `FirmwareUpgradeManager` for the Dart side. The manager
/// uploads the image to the second slot, marks it for one trial start, resets
/// the device, and confirms the image once the device answers again.
public class BlueconnectDfuPlugin: NSObject, FlutterPlugin, DfuHostApi, FirmwareUpgradeDelegate {
    private let dart: DfuFlutterApi
    private var transport: DartTransport?
    private var manager: FirmwareUpgradeManager?
    private var finished: CheckedContinuation<String?, Never>?

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = BlueconnectDfuPlugin(dart: DfuFlutterApi(binaryMessenger: registrar.messenger()))
        DfuHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: instance)
    }

    init(dart: DfuFlutterApi) {
        self.dart = dart
    }

    func parseImage(image: FlutterStandardTypedData) throws -> ImageMessage {
        do {
            let parsed = try McuMgrImage(data: image.data)
            let v = parsed.header.version
            return ImageMessage(
                version: "\(v.major).\(v.minor).\(v.revision)", hash: FlutterStandardTypedData(bytes: parsed.hash))
        } catch {
            throw PigeonError(code: "not-an-image", message: "The file is not a signed firmware image.", details: nil)
        }
    }

    /// The library's async form of the list call runs off the main thread,
    /// where the transport must not be called, so the callback form is used.
    @MainActor
    func readRunning() async throws -> RunningImageMessage {
        // The image list command is a few bytes long, so any frame limit a
        // transport has is enough for it.
        let transport = DartTransport(dart: dart, maxFrameLength: 256)
        self.transport = transport
        defer {
            self.transport = nil
            transport.close()
        }
        let manager = ImageManager(transport: transport)
        return try await withCheckedThrowingContinuation { (reply: CheckedContinuation<RunningImageMessage, Error>) in
            manager.list { [manager] response, error in
                _ = manager
                if let error {
                    reply.resume(throwing: PigeonError(code: "mcumgr", message: error.localizedDescription, details: nil))
                } else {
                    let active = response?.images?.first { $0.active }
                    reply.resume(returning: RunningImageMessage(
                        version: active?.version, hash: FlutterStandardTypedData(bytes: Data(active?.hash ?? []))))
                }
            }
        }
    }

    @MainActor
    func update(image: FlutterStandardTypedData, maxFrameLength: Int64) async throws -> String? {
        let parsed: McuMgrImage
        do {
            parsed = try McuMgrImage(data: image.data)
        } catch {
            return "The file is not a signed firmware image."
        }
        let transport = DartTransport(dart: dart, maxFrameLength: Int(maxFrameLength))
        let manager = FirmwareUpgradeManager(transport: transport, delegate: self)
        self.transport = transport
        self.manager = manager
        defer {
            self.manager = nil
            self.transport = nil
            transport.close()
        }
        var configuration = FirmwareUpgradeConfiguration()
        configuration.upgradeMode = .testAndConfirm
        return await withCheckedContinuation { continuation in
            finished = continuation
            manager.start(
                images: [ImageManager.Image(image: 0, hash: parsed.hash, data: image.data)], using: configuration)
        }
    }

    func cancel() throws {
        manager?.cancel()
    }

    func disconnected() throws {
        transport?.disconnected()
    }

    private func finish(_ failure: String?) {
        finished?.resume(returning: failure)
        finished = nil
    }

    private func report(_ step: UpdateStepMessage) {
        Task { @MainActor in
            try? await dart.stepChanged(step: step)
        }
    }

    // MARK: FirmwareUpgradeDelegate

    public func upgradeDidStart(controller: FirmwareUpgradeController) {}

    public func upgradeStateDidChange(from previousState: FirmwareUpgradeState, to newState: FirmwareUpgradeState) {
        switch newState {
        case .requestMcuMgrParameters, .bootloaderInfo, .validate: report(.checking)
        case .upload: report(.uploading)
        case .test: report(.testing)
        case .reset: report(.resetting)
        case .confirm: report(.confirming)
        default: break
        }
    }

    public func upgradeDidComplete() {
        finish(nil)
    }

    public func upgradeDidFail(inState state: FirmwareUpgradeState, with error: Error) {
        finish(error.localizedDescription)
    }

    public func upgradeDidCancel(state: FirmwareUpgradeState) {
        finish("Canceled")
    }

    public func uploadProgressDidChange(bytesSent: Int, imageSize: Int, timestamp: Date) {
        Task { @MainActor in
            try? await dart.uploadProgress(bytesSent: Int64(bytesSent), imageLength: Int64(imageSize))
        }
    }
}
