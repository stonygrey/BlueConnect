// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.abstractions

import com.stonygrey.blueconnect.secure.IdentityKey
import kotlin.time.Duration
import kotlinx.coroutines.flow.Flow

enum class ScanEventType { ADDED, UPDATED, EXPIRED }

data class ScanEvent(val type: ScanEventType, val advertisement: Advertisement)

/**
 * A BLE central that scans for BlueConnect devices and creates peripherals for
 * them. Backends implement it over the shared
 * [com.stonygrey.blueconnect.core.AdvertisementRegistry].
 */
interface BleScanner {
    /** Every device seen within the last [BlueConnectConstants.SCANNER_EXPIRATION]. */
    val peripherals: List<Advertisement>
    val isScanning: Boolean

    /**
     * The token keys of the app's registrations, one per device and tier. A device
     * whose tokens match one is listed under that key's device id at every
     * address. Set the list again whenever a registration changes.
     */
    var identityKeys: List<IdentityKey>

    /** Starts scanning. Returns once the radio is on and the scan is running. */
    suspend fun start()

    /** Scan events, hot; a late collector sees only what happens after it subscribes. */
    val events: Flow<ScanEvent>

    /** When [id] was last seen, in epoch milliseconds, or null once it has expired. */
    fun lastSeen(id: String): Long?

    /** The device's latest advertisement, or null when it is not in the cache. */
    fun current(id: String): Advertisement?

    /**
     * Waits until the device has advertised at or after [sinceMillis]. Returns
     * false when it has not done so within [timeout].
     */
    suspend fun seenSince(id: String, sinceMillis: Long, timeout: Duration): Boolean

    /**
     * A peripheral for a device still in the cache. Throws [IllegalStateException]
     * once the entry has expired.
     */
    fun createPeripheral(advertisement: Advertisement): BlePeripheral
}
