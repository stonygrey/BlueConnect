// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.android

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.os.Build
import android.os.ParcelUuid
import com.stonygrey.blueconnect.abstractions.AdStructure
import com.stonygrey.blueconnect.abstractions.AddressType
import com.stonygrey.blueconnect.abstractions.AdvertisedState
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.BlePeripheral
import com.stonygrey.blueconnect.abstractions.BleScanner
import com.stonygrey.blueconnect.abstractions.BleTransportException
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.abstractions.PacketDetails
import com.stonygrey.blueconnect.abstractions.ScanEvent
import com.stonygrey.blueconnect.core.AdvertisementRegistry
import com.stonygrey.blueconnect.core.IoLog
import com.stonygrey.blueconnect.secure.IdentityKey
import java.util.UUID
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch

/**
 * The Android scanner: a low-latency scan filtered on the BlueConnect service
 * UUID. Android merges the scan response into the result, so the filter
 * matches the UUID the device sends there.
 *
 * Android lowers the duty cycle of a scan that has run for 5 minutes, and the
 * scan then reports about a tenth of the advertisements. The scanner therefore
 * stops the scan and starts it again every [RESTART_INTERVAL]. The scan
 * cache is kept across a restart.
 */
class AndroidScanner(context: Context, private val options: BlueConnectOptions, private val scope: CoroutineScope) : BleScanner {
    private val appContext = context.applicationContext
    private val adapter: BluetoothAdapter? = appContext.getSystemService(BluetoothManager::class.java)?.adapter
    private val registry = AdvertisementRegistry(minDbm = -127, maxDbm = 20, scope = scope)
    private val serviceUuid = ParcelUuid(UUID.fromString(options.serviceUuid))

    @Volatile
    private var scanning = false
    private var restarts: Job? = null

    private val callback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) = handle(result)

        override fun onBatchScanResults(results: MutableList<ScanResult>) = results.forEach(::handle)

        override fun onScanFailed(errorCode: Int) {
            IoLog.warn("Scan failed: $errorCode")
            scanning = errorCode == SCAN_FAILED_ALREADY_STARTED
        }
    }

    override val peripherals: List<Advertisement> get() = registry.peripherals

    override val isScanning: Boolean get() = scanning

    override val events: Flow<ScanEvent> = registry.events

    override var identityKeys: List<IdentityKey>
        get() = registry.identityKeys
        set(value) {
            registry.identityKeys = value
        }

    override fun lastSeen(id: String): Long? = registry.lastSeen(id)

    override fun current(id: String): Advertisement? = registry.current(id)

    override suspend fun seenSince(id: String, sinceMillis: Long, timeout: Duration): Boolean =
        registry.seenSince(id, sinceMillis, timeout)

    override suspend fun start() {
        val adapter = adapter ?: throw BleTransportException("Bluetooth is unavailable.")
        if (!adapter.isEnabled) {
            throw BleTransportException("Bluetooth is disabled.")
        }
        if (scanning) return
        val scanner = adapter.bluetoothLeScanner ?: throw BleTransportException("Bluetooth is disabled.")
        try {
            startScan(scanner)
            scanning = true
        } catch (e: SecurityException) {
            throw BleTransportException("BLUETOOTH_SCAN not granted", e)
        }
        restarts?.cancel()
        restarts = scope.launch {
            while (true) {
                delay(RESTART_INTERVAL)
                if (!restart()) break
            }
        }
    }

    private fun startScan(scanner: BluetoothLeScanner) {
        val filter = ScanFilter.Builder().setServiceUuid(serviceUuid).build()
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        scanner.startScan(listOf(filter), settings, callback)
    }

    /**
     * Stops the scan and starts it again. Returns false when the scan is
     * not running afterwards, and the restarts then end until [start] is
     * called again. A failed start is not tried again here, because Android
     * refuses an app that starts more than 5 scans in 30 s.
     */
    private fun restart(): Boolean {
        if (!scanning) return false
        val scanner = adapter?.takeIf { it.isEnabled }?.bluetoothLeScanner
        if (scanner == null) {
            scanning = false
            return false
        }
        runCatching {
            scanner.stopScan(callback)
            startScan(scanner)
        }.onFailure {
            IoLog.warn("The scan could not be restarted: ${it.message}")
            scanning = false
        }
        return scanning
    }

    override fun createPeripheral(advertisement: Advertisement): BlePeripheral {
        val cached = registry.current(advertisement.id)
            ?: throw IllegalStateException("'${advertisement.localName}' (${advertisement.id}) is no longer in the scan cache.")
        return AndroidPeripheral(appContext, this, adapter!!, cached, options)
    }

    /** Marks a device as connecting so that the registry does not expire it. */
    internal fun register(id: String) = registry.register(id)

    internal fun unregister(id: String) = registry.unregister(id)

    /** Waits until the device is heard at an address other than [platformId]. */
    internal suspend fun heardAtAnotherAddress(id: String, platformId: String): Advertisement =
        registry.heardAtAnotherAddress(id, platformId)

    private companion object {
        /** Shorter than the 5 minutes after which Android lowers a scan's duty cycle. */
        val RESTART_INTERVAL = 4.minutes
    }

    private fun handle(result: ScanResult) {
        val device = result.device
        val record = result.scanRecord
        // The name comes from this packet only. A registered device stops
        // advertising its serial number when it leaves registration mode, and the
        // row must then stop showing it.
        val name = BlueConnectConstants.displayName(record?.deviceName)
        // Android strips the company id, so the first byte is the status
        // byte. A packet without the manufacturer data leaves the last
        // status and tokens in place.
        val state = record?.getManufacturerSpecificData(options.manufacturerCompanyId)?.let(AdvertisedState::parse)
        val id = registry.identify(device.address, state)
        registry.observe(id, device.address, name, result.isConnectable, state, result.rssi, details(result))
    }

    /**
     * The packet as received. Android reports a legacy advertisement and its
     * scan response as one record padded with zeros to 62 bytes, and
     * [AdStructure.splitJoinedRecord] finds the boundary where the bytes
     * determine it. The record of an extended advertisement is its
     * advertising data alone.
     */
    private fun details(result: ScanResult): PacketDetails {
        val bytes = result.scanRecord?.bytes
        val split = bytes?.takeIf { result.isLegacy }?.let(AdStructure::splitJoinedRecord)
        val significant = bytes?.let { it.copyOfRange(0, AdStructure.parse(it).significantLength) }
        return PacketDetails(
            advertisingData = split?.first ?: significant?.takeIf { !result.isLegacy },
            scanResponse = split?.second,
            joinedRecord = significant?.takeIf { result.isLegacy && split == null },
            isLegacy = result.isLegacy,
            primaryPhy = result.primaryPhy,
            secondaryPhy = result.secondaryPhy.takeIf { it != ScanResult.PHY_UNUSED },
            txPowerDbm = result.txPower.takeIf { it != ScanResult.TX_POWER_NOT_PRESENT },
            reportsTxPower = true,
            // BluetoothDevice.getAddressType is API 35. Below it the type is
            // not reported, and the app shows no address type.
            addressType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                when (result.device.addressType) {
                    BluetoothDevice.ADDRESS_TYPE_PUBLIC -> AddressType.PUBLIC
                    BluetoothDevice.ADDRESS_TYPE_RANDOM -> AddressType.RANDOM
                    else -> null
                }
            } else {
                null
            },
        )
    }
}
