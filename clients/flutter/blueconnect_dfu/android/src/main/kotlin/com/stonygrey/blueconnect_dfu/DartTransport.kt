// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect_dfu

import java.io.IOException
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import no.nordicsemi.android.mcumgr.McuMgrCallback
import no.nordicsemi.android.mcumgr.McuMgrScheme
import no.nordicsemi.android.mcumgr.McuMgrTransport
import no.nordicsemi.android.mcumgr.exception.InsufficientMtuException
import no.nordicsemi.android.mcumgr.exception.McuMgrException
import no.nordicsemi.android.mcumgr.response.McuMgrResponse

/**
 * The transport Nordic's MCUmgr library sends its frames through. Each frame
 * is passed to Dart, which sends it on a Noise session and returns the reply.
 * Dart opens the session when a frame is first sent, and again after the
 * device has reset.
 *
 * Pigeon's calls into Dart are made on the main thread. The library's
 * blocking [send] is called from a worker thread, which waits there for the
 * reply.
 */
internal class DartTransport(
    private val scope: CoroutineScope,
    private val dart: DfuFlutterApi,
    private val maxFrameLength: Int,
) : McuMgrTransport {
    private val observers = CopyOnWriteArraySet<McuMgrTransport.ConnectionObserver>()

    /** The frame is an SMP header and a CBOR body, as on Nordic's Bluetooth transport. */
    override fun getScheme(): McuMgrScheme = McuMgrScheme.BLE

    override fun <T : McuMgrResponse> send(payload: ByteArray, timeout: Long, responseType: Class<T>): T =
        runBlocking { exchange(payload, responseType) }

    override fun <T : McuMgrResponse> send(payload: ByteArray, timeout: Long, responseType: Class<T>, callback: McuMgrCallback<T>) {
        scope.launch {
            try {
                callback.onResponse(exchange(payload, responseType))
            } catch (e: McuMgrException) {
                callback.onError(e)
            }
        }
    }

    private suspend fun <T : McuMgrResponse> exchange(payload: ByteArray, responseType: Class<T>): T {
        // On this exception the library sends shorter upload chunks.
        if (payload.size > maxFrameLength) throw InsufficientMtuException(payload.size, maxFrameLength)
        val reply = try {
            withContext(Dispatchers.Main) { dart.exchange(payload) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw McuMgrException(e.message ?: e.javaClass.simpleName, e)
        }
        try {
            return McuMgrResponse.buildResponse(scheme, reply, responseType)
        } catch (e: IOException) {
            throw McuMgrException(e)
        }
    }

    override fun connect(callback: McuMgrTransport.ConnectionCallback?) {
        scope.launch {
            try {
                dart.connect()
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
        scope.launch { dart.release() }
    }

    /** Dart reports that the session's connection closed. The library's reset step waits for this. */
    fun disconnected() {
        observers.forEach { it.onDisconnected() }
    }

    override fun addObserver(observer: McuMgrTransport.ConnectionObserver) {
        observers.add(observer)
    }

    override fun removeObserver(observer: McuMgrTransport.ConnectionObserver) {
        observers.remove(observer)
    }
}
