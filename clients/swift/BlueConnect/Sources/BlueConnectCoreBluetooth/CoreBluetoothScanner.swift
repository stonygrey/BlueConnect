// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import CoreBluetooth
import Foundation

/// The iOS and Mac Catalyst scanner: one `CBCentralManager` on a private queue,
/// filtered on the BlueConnect service UUID. Duplicates are allowed, so that
/// RSSI, the status byte, and the tokens keep updating.
public final class CoreBluetoothScanner: NSObject, BleScanner, CBCentralManagerDelegate, @unchecked Sendable {
    let options: BlueConnectOptions
    let registry = AdvertisementRegistry(rssiLimits: (minDbm: -127, maxDbm: 0))
    private let queue = DispatchQueue(label: "com.stonygrey.blueconnect.ble")
    private let serviceUuid: CBUUID
    private var central: CBCentralManager!
    private let lock = NSLock()
    /// The `CBPeripheral` each device was last discovered as, by `Advertisement.id`.
    private var nativePeripherals: [String: CBPeripheral] = [:]
    /// The peripheral with a connect in progress or a connection open, by
    /// the identifier of the `CBPeripheral` it used.
    private var connections: [UUID: CoreBluetoothPeripheral] = [:]
    private var startWaiters: [CheckedContinuation<Void, any Error>] = []
    private var startRequested = false

    public init(options: BlueConnectOptions = BlueConnectOptions()) {
        self.options = options
        serviceUuid = CBUUID(string: options.serviceUuid)
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    public var peripherals: [Advertisement] { registry.peripherals }

    public var isScanning: Bool { central.isScanning }

    public func start() async throws {
        if central.isScanning {
            return
        }
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            startRequested = true
            startWaiters.append(continuation)
            lock.unlock()
            tryStartScan()
        }
    }

    public func events() -> AsyncStream<ScanEvent> { registry.events() }

    public var identityKeys: [IdentityKey] {
        get { registry.identityKeys }
        set { registry.identityKeys = newValue }
    }

    public func lastSeen(_ id: String) -> Date? { registry.lastSeen(id) }

    public func current(_ id: String) -> Advertisement? { registry.current(id) }

    public func seenSince(_ id: String, _ since: Date, timeout: Duration) async -> Bool {
        await registry.seenSince(id, since, timeout: timeout)
    }

    /// Waits until the device is discovered as a `CBPeripheral` other than
    /// the one with the identifier `platformId`. Returns nil when the calling
    /// task is cancelled first.
    func heardAtAnotherAddress(_ id: String, platformId: String) async -> Advertisement? {
        await registry.heardAtAnotherAddress(id, platformId: platformId)
    }

    /// The `CBPeripheral` the device was last discovered as. A recognized
    /// device is a new `CBPeripheral` after each address change, so a
    /// connect asks for it at each attempt.
    func native(_ id: String) -> CBPeripheral? {
        lock.lock()
        defer { lock.unlock() }
        return nativePeripherals[id]
    }

    public func createPeripheral(_ advertisement: Advertisement) throws -> any BlePeripheral {
        guard let cached = registry.current(advertisement.id), let native = native(advertisement.id) else {
            throw BlueConnectError.invalidOperation(
                "'\(advertisement.localName)' (\(advertisement.id)) is no longer in the scan cache.")
        }
        return CoreBluetoothPeripheral(scanner: self, central: central, cb: native, advertisement: cached, options: options)
    }

    // MARK: Connection routing

    /// Routes the central's callbacks for `native` to `peripheral`, and
    /// keeps the device's cache entry from expiring.
    func register(_ peripheral: CoreBluetoothPeripheral, native: CBPeripheral) {
        lock.lock()
        connections = connections.filter { $0.value !== peripheral }
        connections[native.identifier] = peripheral
        lock.unlock()
        registry.register(peripheral.id)
    }

    func unregister(_ peripheral: CoreBluetoothPeripheral) {
        lock.lock()
        connections = connections.filter { $0.value !== peripheral }
        lock.unlock()
        registry.unregister(peripheral.id)
    }

    private func connection(for peripheral: CBPeripheral) -> CoreBluetoothPeripheral? {
        lock.lock()
        defer { lock.unlock() }
        return connections[peripheral.identifier]
    }

    // MARK: Scan start

    private func tryStartScan() {
        lock.lock()
        let requested = startRequested
        lock.unlock()
        guard requested else { return }
        switch central.state {
        case .poweredOn:
            if !central.isScanning {
                central.scanForPeripherals(
                    withServices: [serviceUuid],
                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            }
            resumeStartWaiters(nil)
        case .unsupported, .unauthorized:
            resumeStartWaiters(BlueConnectError.transport("Bluetooth is unavailable: \(central.state.rawValue)."))
        default:
            // Unknown, resetting, powered off: keep waiting for the next state update.
            break
        }
    }

    private func resumeStartWaiters(_ error: (any Error)?) {
        lock.lock()
        let waiters = startWaiters
        startWaiters.removeAll()
        lock.unlock()
        for waiter in waiters {
            if let error {
                waiter.resume(throwing: error)
            } else {
                waiter.resume()
            }
        }
    }

    // MARK: CBCentralManagerDelegate

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        tryStartScan()
    }

    public func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        let platformId = peripheral.identifier.uuidString
        // The name comes from the advertisement only. `peripheral.name` is
        // CoreBluetooth's cached copy of the GAP name, and it would still
        // show a name after the device had left registration mode.
        let name = BlueConnectConstants.displayName(advertisementData[CBAdvertisementDataLocalNameKey] as? String)
        let isConnectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? false
        // The manufacturer data holds the company id, the status byte, and
        // the identity tokens. A packet without it leaves the last values
        // in place.
        let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        var state: AdvertisedState?
        if let manufacturer = manufacturerData.flatMap(ManufacturerData.init), manufacturer.companyId == options.manufacturerCompanyId {
            state = manufacturer.state
        }
        let id = registry.identify(platformId: platformId, state: state)
        lock.lock()
        nativePeripherals[id] = peripheral
        lock.unlock()
        registry.observe(
            id: id, platformId: platformId, localName: name, isConnectable: isConnectable, state: state, dbm: RSSI.intValue,
            details: Self.details(advertisementData, manufacturerData: manufacturerData))
    }

    /// The packet details CoreBluetooth gives: the fields it parsed from the
    /// advertising data and the scan response together. It reports no bytes,
    /// no address or address type, no PHY, no PDU type, and no TX power of
    /// the controller, so those details stay nil.
    private static func details(_ advertisementData: [String: Any], manufacturerData: Data?) -> PacketDetails {
        let serviceUuids = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        let fields = ParsedAdvertisementFields(
            manufacturerData: manufacturerData, serviceUuids: serviceUuids,
            localName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
            txPowerLevel: (advertisementData[CBAdvertisementDataTxPowerLevelKey] as? NSNumber)?.intValue)
        return PacketDetails(parsedFields: fields)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connection(for: peripheral)?.onConnected()
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        connection(for: peripheral)?.onConnectFailed(error)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        connection(for: peripheral)?.onDisconnected(error)
    }
}
