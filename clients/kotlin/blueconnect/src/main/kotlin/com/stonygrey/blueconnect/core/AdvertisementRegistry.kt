// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.core

import com.stonygrey.blueconnect.abstractions.AdvertisedState
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import com.stonygrey.blueconnect.abstractions.PacketDetails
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
 *
 * Each entry also counts its packets, the gaps between its advertising
 * events, and the platform ids it has been seen at. An entry that expires or
 * moves to another id starts these again from zero.
 *
 * [clock] gives the time in epoch milliseconds. It is a parameter so that the
 * tests of the packet counts and gaps can set the time of each packet.
 */
class AdvertisementRegistry(
    private val minDbm: Int,
    private val maxDbm: Int,
    scope: CoroutineScope,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val lock = Any()
    private val cache = HashMap<String, Advertisement>()
    private val connections = HashSet<String>()

    /** The packet history of each entry in [cache], by the entry's id. */
    private val histories = HashMap<String, History>()

    private class History {
        val platformIds = HashSet<String>()
        val gaps = ArrayDeque<Long>()

        /** When the first packet of the entry's last advertising event was received. */
        var eventStartMillis: Long? = null
    }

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
     * Waits until the device is heard at a platform id other than
     * [platformId], and returns that advertisement. A recognized device
     * keeps its id when it changes address, so a caller that is connecting to
     * [platformId] learns here that the device has left it.
     */
    suspend fun heardAtAnotherAddress(id: String, platformId: String): Advertisement =
        // The cache is read after the collector is subscribed, as in seenSince.
        _events
            .onSubscription {
                current(id)?.takeIf { it.platformId != platformId }?.let { emit(ScanEvent(ScanEventType.UPDATED, it)) }
            }
            .first { it.type != ScanEventType.EXPIRED && it.advertisement.id == id && it.advertisement.platformId != platformId }
            .advertisement

    /**
     * Works out the [Advertisement.id] for a packet the platform reported under
     * [platformId]. A backend calls this first and keys everything else by the
     * result.
     *
     * A packet whose tokens match one of [identityKeys] gets that key's device
     * id, which is remembered for the platform id. A packet without tokens gets
     * the id remembered for its platform id.
     *
     * A new or cleared registration changes the keys, so the answer can change. The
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
            if (cache[stale]?.platformId == platformId) {
                removed = cache.remove(stale)
                histories.remove(stale)
            }
            id ?: platformId
        }
        removed?.let { _events.tryEmit(ScanEvent(ScanEventType.EXPIRED, it)) }
        return result
    }

    /**
     * Merges one packet into the entry for [id], which [identify] returned
     * for it. [state] is null for a packet without the Stony Grey
     * manufacturer data, and the entry then keeps its status and tokens.
     * [packet] is what the backend reports beyond the parsed fields. When it
     * is null, the entry keeps the details of the last packet that had them.
     */
    fun observe(
        id: String, platformId: String, localName: String, isConnectable: Boolean, state: AdvertisedState?, dbm: Int,
        packet: PacketDetails? = null,
    ) {
        val now = clock()
        val event = synchronized(lock) {
            val previous = cache[id]
            val history = histories.getOrPut(id) { History() }
            // A packet less than SAME_EVENT_MILLIS after the start of the last
            // advertising event is part of that event, such as a scan response
            // that the platform reports apart from its advertisement.
            val eventStart = history.eventStartMillis
            if (eventStart == null || now - eventStart >= SAME_EVENT_MILLIS) {
                if (eventStart != null) {
                    history.gaps.addLast(now - eventStart)
                    if (history.gaps.size > INTERVAL_GAPS) history.gaps.removeFirst()
                }
                history.eventStartMillis = now
            }
            history.platformIds.add(platformId)
            val tokens = state?.identityTokens ?: previous?.identityTokens ?: ByteArray(0)
            val keys = identityKeys.filter { it.deviceId == id }
            val advertisement = Advertisement(
                id,
                platformId,
                localName,
                isConnectable,
                state?.isSecured ?: previous?.isSecured ?: false,
                tokens,
                previous?.let { mergeRssi(it.rssi, dbm) } ?: Rssi(dbm),
                now,
                state?.model ?: previous?.model ?: 0,
                status = state?.status ?: previous?.status ?: 0,
                formatVersion = state?.formatVersion ?: previous?.formatVersion,
                lowTokenMatches = keys.any { it.slot == 0 && it.matches(tokens) },
                highTokenMatches = keys.any { it.slot == 1 && it.matches(tokens) },
                packetCount = (previous?.packetCount ?: 0) + 1,
                firstSeenMillis = previous?.firstSeenMillis ?: now,
                addressSinceMillis = previous?.takeIf { it.platformId == platformId }?.addressSinceMillis ?: now,
                addressesSeen = history.platformIds.size,
                intervalMillis = interval(history.gaps),
                packet = packet ?: previous?.packet,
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

    /**
     * The median of the gaps shorter than 1.5 times a base gap. A scanner does
     * not receive every advertising event, so some gaps span two or more
     * intervals. Android reports a scannable advertisement only together with
     * its scan response, and it does not receive a scan response for every
     * advertisement, so it often reports fewer than half of them.
     *
     * The base gap is the gap one eighth of the way up the sorted gaps, so
     * that a few gaps shorter than the interval do not set it.
     */
    private fun interval(gaps: Collection<Long>): Long? {
        if (gaps.isEmpty()) return null
        val sorted = gaps.sorted()
        val base = sorted[sorted.size / 8]
        return median(sorted.filter { it * 2 < base * 3 })
    }

    private fun median(gaps: Collection<Long>): Long {
        val sorted = gaps.sorted()
        val middle = sorted.size / 2
        return if (sorted.size % 2 == 1) sorted[middle] else (sorted[middle - 1] + sorted[middle]) / 2
    }

    private fun mergeRssi(previous: Rssi, dbm: Int): Rssi =
        if (dbm > minDbm && dbm < maxDbm) Rssi(dbm, minOf(previous.minDbm, dbm), maxOf(previous.maxDbm, dbm)) else previous

    private companion object {
        /** The number of recent gaps that [Advertisement.intervalMillis] is worked out from. */
        const val INTERVAL_GAPS = 32

        /** The shortest advertising interval that Bluetooth LE allows, in milliseconds. */
        const val SAME_EVENT_MILLIS = 20L
    }

    private fun expireStaleEntries() {
        val cutoff = clock() - BlueConnectConstants.SCANNER_EXPIRATION.inWholeMilliseconds
        val expired = synchronized(lock) {
            val stale = cache.values.filter { it.timestampMillis < cutoff && it.id !in connections }
            for (advertisement in stale) {
                cache.remove(advertisement.id)
                histories.remove(advertisement.id)
            }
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
