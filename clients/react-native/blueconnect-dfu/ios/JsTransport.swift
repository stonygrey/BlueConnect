// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation
import iOSMcuManagerLibrary

/// The transport Nordic's MCUmgr library sends its frames through. Each frame
/// is sent to JavaScript in an `exchange` event, which carries a request id.
/// JavaScript sends the frame on a Noise session and calls the module's
/// `reply` function with the same id and the reply frame. JavaScript opens the
/// session when a frame is first sent, and again after the device has reset.
///
/// An Expo module can send JavaScript an event and cannot call it, which is
/// why the reply comes back as a separate call. Every member is used on the
/// main thread, where the library calls a transport.
final class JsTransport: McuMgrTransport {
  /// The library's limit on the first upload chunk. Later chunks are as long
  /// as the buffer size the device reports, up to `maxFrameLength`.
  var mtu: Int! = 1024
  let mode: McuMgrTransportMode = .default

  private let maxFrameLength: Int
  private let sendEvent: (String, [String: Any]) -> Void
  private var observers: [ConnectionObserver] = []
  private var pending: [Int: (Data?, String?) -> Void] = [:]
  private var nextId = 0

  init(maxFrameLength: Int, sendEvent: @escaping (String, [String: Any]) -> Void) {
    self.maxFrameLength = maxFrameLength
    self.sendEvent = sendEvent
  }

  /// The frame is an SMP header and a CBOR body, as on Nordic's Bluetooth
  /// transport.
  func getScheme() -> McuMgrScheme { .ble }

  /// This transport has one mode.
  func switchMode(to newMode: McuMgrTransportMode, with modeParameter: Any?) throws {}

  func send<T: McuMgrResponse>(data: Data, timeout: Int, autoRetry: Bool, callback: @escaping McuMgrCallback<T>) {
    // On this error the library sends shorter upload chunks.
    guard data.count <= maxFrameLength else {
      callback(nil, McuMgrTransportError.insufficientMtu(mtu: 1024))
      return
    }
    request("exchange", ["frame": data.base64EncodedString()]) { frame, error in
      if let error {
        callback(nil, JsTransportError(message: error))
        return
      }
      do {
        let response: T = try McuMgrResponse.buildResponse(scheme: .ble, data: frame)
        callback(response, nil)
      } catch {
        callback(nil, error)
      }
    }
  }

  /// Sends an event that JavaScript answers through `reply`.
  private func request(_ name: String, _ body: [String: Any], _ answer: @escaping (Data?, String?) -> Void) {
    nextId += 1
    pending[nextId] = answer
    sendEvent(name, body.merging(["id": nextId]) { a, _ in a })
  }

  /// JavaScript's answer to the request with `id`: a frame, nothing, or an error.
  func reply(id: Int, frame: Data?, error: String?) {
    pending.removeValue(forKey: id)?(frame, error)
  }

  func connect(_ callback: @escaping ConnectionCallback) {
    request("connect", [:]) { _, error in
      if let error {
        callback(.failed(JsTransportError(message: error)))
      } else {
        callback(.connected)
      }
    }
  }

  func close() {
    observers.removeAll()
    sendEvent("release", [:])
    let waiting = pending.values
    pending.removeAll()
    for answer in waiting {
      answer(nil, "The transport was released.")
    }
  }

  /// JavaScript reports that the session's connection closed. The library's
  /// reset step waits for this.
  func disconnected() {
    for observer in observers {
      observer.transport(self, didChangeStateTo: .disconnected(expected: false))
    }
  }

  func addObserver(_ observer: ConnectionObserver) {
    observers.append(observer)
  }

  func removeObserver(_ observer: ConnectionObserver) {
    observers.removeAll { $0 === observer }
  }
}

struct JsTransportError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}
