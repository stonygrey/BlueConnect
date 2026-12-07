// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.abstractions

import kotlinx.coroutines.flow.Flow

enum class ConnectionState { DISCONNECTED, CONNECTED }

/**
 * One GATT connection to a BlueConnect device. [read] returns one ATT value
 * (one notification); [write] sends raw bytes, split at [mtu]. Segmentation
 * is above this in [com.stonygrey.blueconnect.core.SegmentLink].
 */
interface BlePeripheral {
    val advertisement: Advertisement
    val isConnected: Boolean

    /** The ATT payload size, already `ATT_MTU - 3`. Zero when not connected. */
    val mtu: Int

    /** Connects with the retry policy in [BlueConnectOptions]. */
    suspend fun connect()

    suspend fun disconnect()

    /** The next received ATT value. Cancellable. */
    suspend fun read(): ByteArray

    /**
     * Sends the bytes as ATT values of [mtu] bytes, the last one shorter when
     * the bytes do not divide evenly, in order. The call returns when the
     * device has acknowledged the last value. The values before it are sent
     * without acknowledgement, so several go in one connection event.
     */
    suspend fun write(bytes: ByteArray)

    /** Connection state changes, hot. */
    val states: Flow<ConnectionState>

    /** Disconnects if connected and releases the platform object. Idempotent. */
    suspend fun close()
}
