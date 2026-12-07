// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

/** The signal strength of a device's latest advertisement at one moment. */
data class RssiReading(val atMillis: Long, val dbm: Int)

/**
 * The signal strength of each scanned device over the last [WINDOW_MILLIS],
 * which the device list draws as a graph. An instance does not change.
 * [add] returns the next one.
 *
 * [devices] has the readings of each device by its scanner id, oldest first.
 * A device with no reading in the window is not in it. [takenMillis] is when
 * the latest readings were taken.
 */
class RssiHistory private constructor(val devices: Map<String, List<RssiReading>>, val takenMillis: Long) {
    /** A device of the scan list: its scanner id, the RSSI of its latest advertisement, and when that arrived. */
    data class Heard(val id: String, val dbm: Int, val heardMillis: Long)

    companion object {
        /** How far back the history goes. The graph is watched while a phone or a board is moved, and a minute shows that movement. */
        const val WINDOW_MILLIS = 60_000L

        /**
         * The time between readings. A device advertises about ten times a
         * second at the default interval of 100 ms, and the graph has room
         * for one point a second.
         */
        const val PERIOD_MILLIS = 1_000L

        val EMPTY = RssiHistory(emptyMap(), Long.MIN_VALUE)
    }

    /**
     * The history at [nowMillis]. Less than [PERIOD_MILLIS] after the last
     * readings, it is this instance. Otherwise each device of [heard] that
     * has advertised since the last readings gets one reading, and every
     * reading older than [WINDOW_MILLIS] is dropped. A device that has not
     * advertised gets none, so its line stops where its advertisements did.
     */
    fun add(nowMillis: Long, heard: List<Heard>): RssiHistory {
        if (nowMillis < takenMillis + PERIOD_MILLIS) return this
        val cutoff = nowMillis - WINDOW_MILLIS
        val next = HashMap<String, List<RssiReading>>()
        for ((id, readings) in devices) {
            val kept = readings.filter { it.atMillis >= cutoff }
            if (kept.isNotEmpty()) next[id] = kept
        }
        for (device in heard) {
            if (device.heardMillis > takenMillis) {
                next[device.id] = next[device.id].orEmpty() + RssiReading(nowMillis, device.dbm)
            }
        }
        return RssiHistory(next, nowMillis)
    }
}

/**
 * The scale of the signal strength graph. It is fixed, so a line keeps its
 * height when another device comes into range.
 */
object RssiScale {
    /** The bottom of the scale, in dBm. A weaker reading is drawn on the baseline. */
    const val WEAKEST_DBM = -100

    /** The top of the scale, in dBm. A stronger reading is drawn at the top. */
    const val STRONGEST_DBM = -30

    /** The height of [dbm] on the scale: 0 at [WEAKEST_DBM] and below, 1 at [STRONGEST_DBM] and above. */
    fun level(dbm: Int): Float =
        (dbm.coerceIn(WEAKEST_DBM, STRONGEST_DBM) - WEAKEST_DBM) / (STRONGEST_DBM - WEAKEST_DBM).toFloat()

    /** Where a reading taken at [atMillis] is across the graph at [nowMillis]: 0 at [RssiHistory.WINDOW_MILLIS] ago and before, 1 now. */
    fun position(atMillis: Long, nowMillis: Long): Float =
        (1 - (nowMillis - atMillis) / RssiHistory.WINDOW_MILLIS.toFloat()).coerceIn(0f, 1f)
}

/**
 * Which devices have a coloured line in the signal strength graph, and
 * which of the [SLOTS] colours each has. A device keeps its colour until it
 * is toggled off or its colour is taken, so the lines are not repainted
 * when another device is toggled. An instance does not change. [toggle]
 * returns the next one. The colours are kept in memory only.
 */
class RssiColours private constructor(
    /** Device id and slot, in the order the devices were coloured. */
    private val coloured: List<Pair<String, Int>>,
) {
    companion object {
        /** How many colours there are. `RssiCard` has their values for the light and the dark theme. */
        const val SLOTS = 8

        val EMPTY = RssiColours(emptyList())
    }

    /** The device's slot, from 0, or null when its line is grey. */
    fun slotOf(id: String): Int? = coloured.firstOrNull { it.first == id }?.second

    /**
     * Removes the device's colour, or gives it the lowest slot that is free.
     * When every slot is taken, the device that was coloured first loses its
     * colour and this device gets that slot.
     */
    fun toggle(id: String): RssiColours {
        if (slotOf(id) != null) return RssiColours(coloured.filter { it.first != id })
        if (coloured.size == SLOTS) return RssiColours(coloured.drop(1) + (id to coloured.first().second))
        val free = (0 until SLOTS).first { slot -> coloured.none { it.second == slot } }
        return RssiColours(coloured + (id to free))
    }
}
