// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.core

import com.stonygrey.blueconnect.abstractions.AdvertisedState
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import com.stonygrey.blueconnect.abstractions.Rssi
import com.stonygrey.blueconnect.abstractions.ScanEvent
import com.stonygrey.blueconnect.abstractions.ScanEventType
import com.stonygrey.blueconnect.secure.IdentityKey
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.onSubscription
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The scan cache every backend shares: the last advertisement per device, the
 * identity keys, the event flow, the devices with a connect in progress (which
 * do not expire), and the 5 s expiry sweep. A lock guards it, because backends
 * call [observe] from the platform's scan callback thread.
 */
class AdvertisementRegistry(
    private val minDbm: Int,
    private val maxDbm: Int,
    scope: CoroutineScope,
) {
    private val lock = Any()
    private val cache = HashMap<String, Advertisement>()
    private val connections = HashSet<String>()

    /** The device id last recognized at each platform id. */
    private val resolved = HashMap<String, String>()

    @Volatile
    var identityKeys: List<IdentityKey> = emptyList()
    private val _events = MutableSharedFlow<ScanEvent>(extraBufferCapacity = 256, onBufferOverflow = BufferOverflow.DROP_OLDEST)
    private val expiry: Job = scope.launch {
        while (isActive) {
            delay(5.seconds)
            expireStaleEntries()
        }
    }

    val events: SharedFlow<ScanEvent> = _events

    val peripherals: List<Advertisement>
        get() = synchronized(lock) { cache.values.toList() }

    /** The device's latest advertisement, or null when it is not in the cache. */
    fun current(id: String): Advertisement? = synchronized(lock) { cache[id] }

    fun lastSeen(id: String): Long? = current(id)?.timestampMillis

    /**
     * Waits until the device has advertised at or after [sinceMillis]. Returns
     * false when it has not done so within [timeout].
     */
    suspend fun seenSince(id: String, sinceMillis: Long, timeout: Duration): Boolean =
        withTimeoutOrNull(timeout) {
            // The cache is read after the collector is subscribed, so a
            // packet that arrives between the two is not missed.
            _events
                .onSubscription {
                    current(id)?.takeIf { it.timestampMillis >= sinceMillis }?.let { emit(ScanEvent(ScanEventType.UPDATED, it)) }
                }
                .first { it.type != ScanEventType.EXPIRED && it.advertisement.id == id }
            true
        } ?: false

    /**
     * Works out the [Advertisement.id] for a packet the platform reported under
     * [platformId]. A backend calls this first and keys everything else by the
     * result.
     *
     * A packet whose tokens match one of [identityKeys] gets that key's device
     * id, which is remembered for the platform id. A packet without tokens gets
     * the id remembered for its platform id.
     *
     * Pairing and unpairing change the keys, so the answer can change. The
     * entry under the old answer is then removed, so the device is not listed
     * twice.
     */
    fun identify(platformId: String, state: AdvertisedState?): String {
        var removed: Advertisement? = null
        val result = synchronized(lock) {
            val known = resolved[platformId]
            if (state == null) return known ?: platformId
            val id = identityKeys.firstOrNull { it.matches(state.identityTokens) }?.deviceId
            if (id == known) return id ?: platformId
            if (id == null) resolved.remove(platformId) else resolved[platformId] = id
            // The entry under the old answer belongs to this platform id only
            // if the device was last seen there. A recognized device that has
            // since been seen at another address keeps its entry.
            val stale = known ?: platformId
            if (cache[stale]?.platformId == platformId) removed = cache.remove(stale)
            id ?: platformId
        }
        removed?.let { _events.tryEmit(ScanEvent(ScanEventType.EXPIRED, it)) }
        return result
    }

    /**
     * Merges one packet into the entry for [id], which [identify] returned
     * for it. [state] is null for a packet without the Stony Grey
     * manufacturer data, and the entry then keeps its status and tokens.
     */
    fun observe(id: String, platformId: String, localName: String, isConnectable: Boolean, state: AdvertisedState?, dbm: Int) {
        val now = System.currentTimeMillis()
        val event = synchronized(lock) {
            val previous = cache[id]
            val advertisement = Advertisement(
                id,
                platformId,
                localName,
                isConnectable,
                state?.isSecured ?: previous?.isSecured ?: false,
                state?.identityTokens ?: previous?.identityTokens ?: ByteArray(0),
                previous?.let { mergeRssi(it.rssi, dbm) } ?: Rssi(dbm),
                now,
            )
            cache[id] = advertisement
            ScanEvent(if (previous == null) ScanEventType.ADDED else ScanEventType.UPDATED, advertisement)
        }
        _events.tryEmit(event)
    }

    /** Marks a device as connecting or connected so that it is not expired while it has stopped advertising. */
    fun register(id: String) = synchronized(lock) { connections.add(id) }

    fun unregister(id: String) = synchronized(lock) { connections.remove(id) }

    fun close() {
        expiry.cancel()
    }

    private fun mergeRssi(previous: Rssi, dbm: Int): Rssi =
        if (dbm > minDbm && dbm < maxDbm) Rssi(dbm, minOf(previous.minDbm, dbm), maxOf(previous.maxDbm, dbm)) else previous

    private fun expireStaleEntries() {
        val cutoff = System.currentTimeMillis() - BlueConnectConstants.SCANNER_EXPIRATION.inWholeMilliseconds
        val expired = synchronized(lock) {
            val stale = cache.values.filter { it.timestampMillis < cutoff && it.id !in connections }
            for (advertisement in stale) cache.remove(advertisement.id)
            // A platform id is remembered only while its device was last
            // seen there. A recognized device leaves one behind at every
            // address change.
            resolved.entries.removeAll { cache[it.value]?.platformId != it.key }
            stale
        }
        for (advertisement in expired) {
            _events.tryEmit(ScanEvent(ScanEventType.EXPIRED, advertisement))
        }
    }
}
