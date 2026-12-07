// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
import SwiftProtobuf

/// The application commands of `proto/application.proto`. Each method encodes
/// an `Application_Request`, sends it with `SecurePeripheral.send`, and
/// decodes the `Application_Response`. `send` throws a `CommandError` when the
/// device answers a command with a status other than OK.
extension SecurePeripheral {
    /// Reads the chip's temperature sensor, in degrees Celsius. Either tier
    /// may run it.
    func getTemperature() async throws -> Double {
        var request = Application_Request()
        request.getTemperature = Application_GetTemperatureRequest()
        guard case .temperature(let result) = try await invoke(request) else { throw Self.unexpected("temperature") }
        return result.celsius
    }

    /// Reads the time between two of the device's advertisements, in
    /// milliseconds. High privilege.
    func getAdvertisingInterval() async throws -> UInt32 {
        var request = Application_Request()
        request.getAdvertisingInterval = Application_GetAdvertisingIntervalRequest()
        guard case .advertisingInterval(let result) = try await invoke(request) else { throw Self.unexpected("advertising interval") }
        return result.intervalMs
    }

    /// Sets the time between two of the device's advertisements, from 20 to
    /// 2000 ms, and returns the interval the device stored. The device uses
    /// it the next time it advertises. High privilege.
    func setAdvertisingInterval(_ milliseconds: UInt32) async throws -> UInt32 {
        var request = Application_Request()
        request.setAdvertisingInterval.intervalMs = milliseconds
        guard case .advertisingInterval(let result) = try await invoke(request) else { throw Self.unexpected("advertising interval") }
        return result.intervalMs
    }

    /// Sends one application request and returns the result of the response.
    private func invoke(_ request: Application_Request) async throws -> Application_Response.OneOf_Result? {
        let reply = try await send(try request.serializedData())
        do {
            return try Application_Response(serializedBytes: reply).result
        } catch {
            throw BlueConnectError.transport("The device's response is not an application response.")
        }
    }

    private static func unexpected(_ expected: String) -> BlueConnectError {
        .transport("The response did not carry the \(expected) result that was expected.")
    }
}
