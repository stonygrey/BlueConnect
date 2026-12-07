// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect

import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.BlePeripheral
import com.stonygrey.blueconnect.abstractions.BleTransportException
import com.stonygrey.blueconnect.abstractions.ConnectionState
import com.stonygrey.blueconnect.abstractions.Rssi
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.emptyFlow

val pipeAdvertisement = Advertisement("pipe", "pipe", "pipe", true, false, ByteArray(0), Rssi(-50), System.currentTimeMillis())

fun payload(length: Int): ByteArray = ByteArray(length) { it.toByte() }

/**
 * Test double: inbound ATT values are queued by the test, outbound writes are
 * recorded and can be scripted to fail.
 */
class ScriptedPipe : BlePeripheral {
    private val inbound = Channel<ByteArray>(Channel.UNLIMITED)
    private val writtenItems = ArrayList<ByteArray>()
    private var failAt: Int? = null

    override var mtu: Int = 20
    override val advertisement = pipeAdvertisement
    override val isConnected = true
    override val states: Flow<ConnectionState> = emptyFlow()

    val written: List<ByteArray> get() = synchronized(writtenItems) { writtenItems.toList() }

    fun enqueue(vararg bytes: Int) {
        inbound.trySend(ByteArray(bytes.size) { bytes[it].toByte() })
    }

    fun failOnWrite(index: Int) {
        failAt = index
    }

    override suspend fun connect() {}

    override suspend fun disconnect() {}

    override suspend fun read(): ByteArray = inbound.receive()

    override suspend fun write(bytes: ByteArray) {
        synchronized(writtenItems) {
            for (value in attValues(bytes, mtu)) {
                if (failAt == writtenItems.size) {
                    failAt = null
                    throw BleTransportException("scripted write failure")
                }
                writtenItems.add(value)
            }
        }
    }

    override suspend fun close() {
        inbound.close()
    }
}

/**
 * Two cross-wired in-memory peripherals. Each [write] is one ATT value.
 * [dropped] disconnects a pipe as a device does when it ends the connection.
 * [droppedDuringRead] does the same and fails the read in progress before
 * any state is emitted.
 */
class LoopbackPipe private constructor(override var mtu: Int) : BlePeripheral {
    private val inbound = Channel<ByteArray>(Channel.UNLIMITED)
    private lateinit var peer: LoopbackPipe
    private val _states = MutableSharedFlow<ConnectionState>(extraBufferCapacity = 4)

    override val advertisement = pipeAdvertisement

    @Volatile
    override var isConnected = true
        private set
    override val states: Flow<ConnectionState> = _states

    /** Whether the pipe was connected when [close] was called; null before the call. */
    @Volatile
    var connectedAtClose: Boolean? = null
        private set

    fun dropped() {
        isConnected = false
        _states.tryEmit(ConnectionState.DISCONNECTED)
    }

    fun droppedDuringRead() {
        isConnected = false
        inbound.close(BleTransportException("disconnected"))
    }

    companion object {
        fun pair(mtu: Int = 20): Pair<LoopbackPipe, LoopbackPipe> {
            val a = LoopbackPipe(mtu)
            val b = LoopbackPipe(mtu)
            a.peer = b
            b.peer = a
            return a to b
        }
    }

    override suspend fun connect() {}

    override suspend fun disconnect() {}

    override suspend fun read(): ByteArray = inbound.receive()

    override suspend fun write(bytes: ByteArray) {
        for (value in attValues(bytes, mtu)) peer.inbound.trySend(value)
    }

    override suspend fun close() {
        connectedAtClose = isConnected
        isConnected = false
        inbound.close()
    }
}

/** The ATT values a peripheral sends the bytes of one write as: each [mtu] bytes long, and the last one shorter. */
internal fun attValues(bytes: ByteArray, mtu: Int): List<ByteArray> {
    val size = maxOf(1, mtu)
    return (bytes.indices step size).map { bytes.copyOfRange(it, minOf(it + size, bytes.size)) }
}
