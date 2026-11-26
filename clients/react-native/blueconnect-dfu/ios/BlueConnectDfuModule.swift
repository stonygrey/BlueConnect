// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import ExpoModulesCore
import Foundation
import iOSMcuManagerLibrary

/// Runs Nordic's `FirmwareUpgradeManager` for the JavaScript side. The manager
/// uploads the image to the second slot, marks it for one trial start, resets
/// the device, and confirms the image once the device answers again.
///
/// The library is called on the main thread, so every function that touches
/// it runs on the main queue.
public final class BlueConnectDfuModule: Module, FirmwareUpgradeDelegate {
  private var transport: JsTransport?
  private var manager: FirmwareUpgradeManager?
  private var finished: Promise?

  public func definition() -> ModuleDefinition {
    Name("BlueConnectDfu")

    Events("exchange", "connect", "release", "step", "progress")

    Function("parseImage") { (image: Data) -> [String: Any] in
      guard let parsed = try? McuMgrImage(data: image) else {
        throw Exception(name: "not-an-image", description: "The file is not a signed firmware image.")
      }
      let v = parsed.header.version
      return ["version": "\(v.major).\(v.minor).\(v.revision)", "hash": parsed.hash]
    }

    // The library's async form of the list call runs off the main thread,
    // where the transport must not be called, so the callback form is used.
    AsyncFunction("readRunning") { (promise: Promise) in
      // The image list command is a few bytes long, so any frame limit a
      // transport has is enough for it.
      let transport = self.open(maxFrameLength: 256)
      let manager = ImageManager(transport: transport)
      manager.list { [manager] response, error in
        _ = manager
        self.close(transport)
        if let error {
          promise.reject("mcumgr", error.localizedDescription)
        } else {
          let active = response?.images?.first { $0.active }
          promise.resolve(["version": active?.version as Any, "hash": Data(active?.hash ?? [])])
        }
      }
    }.runOnQueue(.main)

    AsyncFunction("update") { (image: Data, maxFrameLength: Int, promise: Promise) in
      guard let parsed = try? McuMgrImage(data: image) else {
        promise.resolve("The file is not a signed firmware image.")
        return
      }
      let transport = self.open(maxFrameLength: maxFrameLength)
      let manager = FirmwareUpgradeManager(transport: transport, delegate: self)
      self.manager = manager
      self.finished = promise
      var configuration = FirmwareUpgradeConfiguration()
      configuration.upgradeMode = .testAndConfirm
      manager.start(images: [ImageManager.Image(image: 0, hash: parsed.hash, data: image)], using: configuration)
    }.runOnQueue(.main)

    AsyncFunction("cancel") {
      self.manager?.cancel()
    }.runOnQueue(.main)

    AsyncFunction("disconnected") {
      self.transport?.disconnected()
    }.runOnQueue(.main)

    AsyncFunction("reply") { (id: Int, frame: Data?, error: String?) in
      self.transport?.reply(id: id, frame: frame, error: error)
    }.runOnQueue(.main)
  }

  private func open(maxFrameLength: Int) -> JsTransport {
    let transport = JsTransport(maxFrameLength: maxFrameLength) { [weak self] name, body in
      self?.sendEvent(name, body)
    }
    self.transport = transport
    return transport
  }

  private func close(_ transport: JsTransport) {
    transport.close()
    if self.transport === transport {
      self.transport = nil
    }
  }

  private func finish(_ failure: String?) {
    manager = nil
    if let transport {
      close(transport)
    }
    finished?.resolve(failure as Any)
    finished = nil
  }

  // MARK: FirmwareUpgradeDelegate

  public func upgradeDidStart(controller: FirmwareUpgradeController) {}

  public func upgradeStateDidChange(from previousState: FirmwareUpgradeState, to newState: FirmwareUpgradeState) {
    let step: String
    switch newState {
    case .requestMcuMgrParameters, .bootloaderInfo, .validate: step = "checking"
    case .upload: step = "uploading"
    case .test: step = "testing"
    case .reset: step = "resetting"
    case .confirm: step = "confirming"
    default: return
    }
    sendEvent("step", ["step": step])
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
    sendEvent("progress", ["bytesSent": bytesSent, "imageLength": imageSize])
  }
}
