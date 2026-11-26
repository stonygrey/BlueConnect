// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import com.stonygrey.blueconnect.abstractions.ConnectionState
import com.stonygrey.blueconnect.verdigris.VerdigrisPeripheral
import java.io.IOException
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import no.nordicsemi.android.mcumgr.McuMgrCallback
import no.nordicsemi.android.mcumgr.McuMgrScheme
import no.nordicsemi.android.mcumgr.McuMgrTransport
import no.nordicsemi.android.mcumgr.exception.InsufficientMtuException
import no.nordicsemi.android.mcumgr.exception.McuMgrException
import no.nordicsemi.android.mcumgr.exception.McuMgrTimeoutException
import no.nordicsemi.android.mcumgr.response.McuMgrResponse

/**
 * The transport Nordic's MCUmgr library sends its frames through. Each frame
 * goes to the device in a `McuMgr` command on a high privilege Noise session,
 * and the command's reply is the frame MCUmgr answered with.
 *
 * The session is opened by [open] when a frame is first sent, and again after
 * the device has reset into new firmware. [open] finds the device in the scan
 * list, so a device that has changed its address is still reached.
 */
class NoiseMcuMgrTransport(
    private val scope: CoroutineScope,
    private val open: suspend () -> VerdigrisPeripheral,
) : McuMgrTransport {
    private val gate = Mutex()
    private var session: VerdigrisPeripheral? = null
    private var watcher: Job? = null
    private val observers = CopyOnWriteArraySet<McuMgrTransport.ConnectionObserver>()

    /** The frame is an SMP header and a CBOR body, as on Nordic's Bluetooth transport. */
    override fun getScheme(): McuMgrScheme = McuMgrScheme.BLE

    override fun <T : McuMgrResponse> send(payload: ByteArray, timeout: Long, responseType: Class<T>): T =
        runBlocking { exchange(payload, timeout, responseType) }

    override fun <T : McuMgrResponse> send(payload: ByteArray, timeout: Long, responseType: Class<T>, callback: McuMgrCallback<T>) {
        scope.launch {
            try {
                callback.onResponse(exchange(payload, timeout, responseType))
            } catch (e: McuMgrException) {
                callback.onError(e)
            }
        }
    }

    private suspend fun <T : McuMgrResponse> exchange(payload: ByteArray, timeout: Long, responseType: Class<T>): T {
        // On this exception the library sends shorter upload chunks.
        if (payload.size > VerdigrisPeripheral.MAX_MCUMGR_FRAME) {
            throw InsufficientMtuException(payload.size, VerdigrisPeripheral.MAX_MCUMGR_FRAME)
        }
        val reply = gate.withLock {
            try {
                // The library's timeout covers the command and not the connection,
                // which after a reset waits for the device to start advertising.
                val verdigris = connected()
                withTimeout(timeout) { verdigris.mcuMgr(payload) }
            } catch (e: TimeoutCancellationException) {
                throw McuMgrTimeoutException(e)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                drop()
                throw McuMgrException(describe(e), e)
            }
        }
        try {
            return McuMgrResponse.buildResponse(scheme, reply, responseType)
        } catch (e: IOException) {
            throw McuMgrException(e)
        }
    }

    /** The open session, or a new one. Call with [gate] held. */
    private suspend fun connected(): VerdigrisPeripheral {
        session?.let { return it }
        val verdigris = open()
        session = verdigris
        watcher = scope.launch {
            verdigris.peripheral.states.first { it == ConnectionState.DISCONNECTED }
            gate.withLock { if (session === verdigris) drop() }
        }
        observers.forEach { it.onConnected() }
        return verdigris
    }

    /**
     * Closes the session, so that the next frame opens a new one, and reports
     * the disconnection to the library, whose reset step waits for it. Call
     * with [gate] held.
     */
    private suspend fun drop() {
        val verdigris = session ?: return
        session = null
        watcher = null
        verdigris.close()
        observers.forEach { it.onDisconnected() }
    }

    override fun connect(callback: McuMgrTransport.ConnectionCallback?) {
        scope.launch {
            try {
                gate.withLock { connected() }
                callback?.onConnected()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                callback?.onError(e)
            }
        }
    }

    /** This transport has one mode. */
    override fun changeMode(name: String, callback: McuMgrTransport.ModeChangeCallback?): Boolean = false

    override fun release() {
        scope.launch { gate.withLock { drop() } }
    }

    override fun addObserver(observer: McuMgrTransport.ConnectionObserver) {
        observers.add(observer)
    }

    override fun removeObserver(observer: McuMgrTransport.ConnectionObserver) {
        observers.remove(observer)
    }
}
