// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import BlueConnectCoreBluetooth
import Foundation

#if os(iOS)
    import Flutter
#else
    import FlutterMacOS
#endif

/// Runs `CoreBluetoothScanner` and its peripherals for the Dart side. Each
/// scan event of the scanner's registry is sent to Dart with the whole
/// advertisement, and each peripheral's connection states and received values
/// are sent under the handle Dart gave it.
///
/// Pigeon calls the methods on the main thread, and every call to Dart is
/// made from a task on the main actor. Each task awaits Dart's reply before it
/// sends the next value, so the values reach Dart in the order they were
/// produced.
public final class BlueconnectNativePlugin: NSObject, FlutterPlugin, BlueConnectHostApi {
    /// A peripheral, and the tasks that send its states and its values to Dart.
    private struct Connection {
        let peripheral: any BlePeripheral
        let tasks: [Task<Void, Never>]
    }

    private let dart: BlueConnectFlutterApi
    private var scanner: CoreBluetoothScanner?
    private var identityKeys: [IdentityKey] = []
    private var peripherals: [Int64: Connection] = [:]

    public static func register(with registrar: FlutterPluginRegistrar) {
        #if os(iOS)
            let messenger = registrar.messenger()
        #else
            let messenger = registrar.messenger
        #endif
        let instance = BlueconnectNativePlugin(dart: BlueConnectFlutterApi(binaryMessenger: messenger))
        BlueConnectHostApiSetup.setUp(binaryMessenger: messenger, api: instance)
    }

    init(dart: BlueConnectFlutterApi) {
        self.dart = dart
    }

    func start(options: OptionsMessage) async throws -> ScannerInfoMessage {
        let scanner = self.scanner ?? createScanner(options)
        try await translated { try await scanner.start() }
        // CoreBluetooth has no call for the connection interval.
        return ScannerInfoMessage(throughputControl: false)
    }

    func setIdentityKeys(keys: [IdentityKeyMessage]) throws {
        identityKeys = keys.map { IdentityKey(deviceId: $0.deviceId, slot: Int($0.slot), key: $0.key.data) }
        scanner?.identityKeys = identityKeys
    }

    func seenSince(id: String, sinceMillis: Int64, timeoutMillis: Int64) async throws -> Bool {
        guard let scanner else { return false }
        return await scanner.seenSince(
            id, Date(timeIntervalSince1970: Double(sinceMillis) / 1000), timeout: .milliseconds(timeoutMillis))
    }

    func createPeripheral(handle: Int64, id: String) throws {
        guard let scanner else {
            throw PigeonError(code: "invalid-operation", message: "The scanner has not been started.", details: nil)
        }
        guard let advertisement = scanner.current(id) else {
            throw PigeonError(code: "invalid-operation", message: "'\(id)' is no longer in the scan cache.", details: nil)
        }
        let peripheral = try translated { try scanner.createPeripheral(advertisement) }
        let dart = self.dart
        let states = peripheral.states()
        let stateTask = Task { @MainActor in
            for await state in states {
                try? await dart.connectionStateChanged(handle: handle, state: state.message)
            }
        }
        let valueTask = Task { @MainActor in
            // read() fails once close() has closed the peripheral's queue,
            // and when this task is cancelled.
            while let value = try? await peripheral.read() {
                try? await dart.received(handle: handle, value: FlutterStandardTypedData(bytes: value))
            }
        }
        peripherals[handle] = Connection(peripheral: peripheral, tasks: [stateTask, valueTask])
    }

    func connect(handle: Int64) async throws -> Int64 {
        let peripheral = try peripheral(handle)
        try await translated { try await peripheral.connect() }
        return Int64(peripheral.mtu)
    }

    func disconnect(handle: Int64) async throws {
        let peripheral = try peripheral(handle)
        try await translated { try await peripheral.disconnect() }
    }

    func write(handle: Int64, bytes: FlutterStandardTypedData) async throws {
        let peripheral = try peripheral(handle)
        try await translated { try await peripheral.write(bytes.data) }
    }

    /// CoreBluetooth has no call for the connection interval, and `start`
    /// reports that to Dart, so Dart does not make this call.
    func requestHighThroughput(handle: Int64) throws {}

    func close(handle: Int64) async throws {
        guard let connection = peripherals.removeValue(forKey: handle) else { return }
        await connection.peripheral.close()
        connection.tasks.forEach { $0.cancel() }
    }

    private func createScanner(_ options: OptionsMessage) -> CoreBluetoothScanner {
        var native = BlueConnectOptions()
        native.serviceUuid = options.serviceUuid
        native.rxCharacteristicUuid = options.rxCharacteristicUuid
        native.txCharacteristicUuid = options.txCharacteristicUuid
        native.manufacturerCompanyId = UInt16(truncatingIfNeeded: options.manufacturerCompanyId)
        native.connectTimeout = .milliseconds(options.connectTimeoutMillis)
        native.connectRetryTimeout = .milliseconds(options.connectRetryTimeoutMillis)
        native.retryOnlyWhileAdvertising = options.retryOnlyWhileAdvertising
        let scanner = CoreBluetoothScanner(options: native)
        scanner.identityKeys = identityKeys
        let events = scanner.events()
        let dart = self.dart
        Task { @MainActor in
            for await event in events {
                try? await dart.scanEvent(type: event.type.message, advertisement: event.advertisement.message)
            }
        }
        self.scanner = scanner
        return scanner
    }

    private func peripheral(_ handle: Int64) throws -> any BlePeripheral {
        guard let connection = peripherals[handle] else {
            throw PigeonError(code: "invalid-operation", message: "The peripheral has been closed.", details: nil)
        }
        return connection.peripheral
    }
}

/// Runs `body` and reports the library's errors to Dart under the codes the
/// Dart library reads. Cancellation is not translated.
private func translated<T>(_ body: () async throws -> T) async throws -> T {
    do {
        return try await body()
    } catch let error as BlueConnectError {
        throw error.pigeonError
    }
}

private func translated<T>(_ body: () throws -> T) throws -> T {
    do {
        return try body()
    } catch let error as BlueConnectError {
        throw error.pigeonError
    }
}

extension BlueConnectError {
    fileprivate var pigeonError: PigeonError {
        let code =
            switch self {
            case .transport: "transport"
            case .linkSecurity: "link-security"
            case .invalidOperation: "invalid-operation"
            case .timeout: "timeout"
            }
        return PigeonError(code: code, message: description, details: nil)
    }
}

extension ScanEventType {
    fileprivate var message: ScanEventTypeMessage {
        switch self {
        case .added: .added
        case .updated: .updated
        case .expired: .expired
        }
    }
}

extension ConnectionState {
    fileprivate var message: ConnectionStateMessage {
        switch self {
        case .connected: .connected
        case .disconnected: .disconnected
        }
    }
}

extension Date {
    fileprivate var epochMillis: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}

extension Advertisement {
    fileprivate var message: AdvertisementMessage {
        AdvertisementMessage(
            id: id, platformId: platformId, localName: localName, isConnectable: isConnectable, isSecured: isSecured,
            model: Int64(model), identityTokens: FlutterStandardTypedData(bytes: identityTokens),
            rssiDbm: Int64(rssi.valueDbm), rssiMinDbm: Int64(rssi.minDbm), rssiMaxDbm: Int64(rssi.maxDbm),
            timestampMillis: timestamp.epochMillis, status: state.map { Int64($0.status) },
            formatVersion: state?.formatVersion.map { Int64($0) }, packetCount: Int64(packetCount),
            firstSeenMillis: firstSeen.epochMillis, addressSinceMillis: addressSince.epochMillis,
            addressesSeen: Int64(addressesSeen), intervalMillis: interval.map { Int64($0) },
            lowTokenMatches: lowTokenMatches, highTokenMatches: highTokenMatches, details: details?.message)
    }
}

extension PacketDetails {
    fileprivate var message: PacketDetailsMessage {
        PacketDetailsMessage(
            advertisingData: advertisingData.map { FlutterStandardTypedData(bytes: $0) },
            scanResponse: scanResponse.map { FlutterStandardTypedData(bytes: $0) },
            joinedRecord: joinedRecord.map { FlutterStandardTypedData(bytes: $0) },
            parsedFields: parsedFields.map {
                ParsedFieldsMessage(
                    manufacturerData: $0.manufacturerData.map { FlutterStandardTypedData(bytes: $0) },
                    serviceUuids: $0.serviceUuids, localName: $0.localName,
                    txPowerLevel: $0.txPowerLevel.map { Int64($0) })
            },
            isLegacy: isLegacy, primaryPhy: primaryPhy.map { Int64($0) }, secondaryPhy: secondaryPhy.map { Int64($0) },
            txPower: txPower.map { Int64($0) }, reportsTxPower: false,
            addressType: addressType.map { $0 == .public ? AddressTypeMessage.publicAddress : .randomAddress }, pduType: pduType)
    }
}
