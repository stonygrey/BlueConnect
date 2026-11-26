// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.dfu

import android.util.Base64
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import no.nordicsemi.android.mcumgr.McuMgrCallback
import no.nordicsemi.android.mcumgr.McuMgrScheme
import no.nordicsemi.android.mcumgr.McuMgrTransport
import no.nordicsemi.android.mcumgr.exception.InsufficientMtuException
import no.nordicsemi.android.mcumgr.exception.McuMgrException
import no.nordicsemi.android.mcumgr.response.McuMgrResponse

/**
 * The transport Nordic's MCUmgr library sends its frames through. Each frame
 * is sent to JavaScript in an `exchange` event, which carries a request id.
 * JavaScript sends the frame on a Noise session and calls the module's `reply`
 * function with the same id and the reply frame. JavaScript opens the session
 * when a frame is first sent, and again after the device has reset.
 *
 * An Expo module can send JavaScript an event and cannot call it, which is
 * why the reply comes back as a separate call.
 */
internal class JsTransport(
    private val scope: CoroutineScope,
    private val maxFrameLength: Int,
    private val send: (name: String, body: Map<String, Any?>) -> Unit,
) : McuMgrTransport {
    private val observers = CopyOnWriteArraySet<McuMgrTransport.ConnectionObserver>()
    private val pending = ConcurrentHashMap<Int, CompletableDeferred<ByteArray?>>()
    private val nextId = AtomicInteger()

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
        val reply = request("exchange", mapOf("frame" to Base64.encodeToString(payload, Base64.NO_WRAP)))
            ?: throw McuMgrException("JavaScript returned no reply frame.")
        try {
            return McuMgrResponse.buildResponse(scheme, reply, responseType)
        } catch (e: IOException) {
            throw McuMgrException(e)
        }
    }

    /** Sends an event that JavaScript answers through [reply], and waits for the answer. */
    private suspend fun request(name: String, body: Map<String, Any?>): ByteArray? {
        val id = nextId.incrementAndGet()
        val answer = CompletableDeferred<ByteArray?>()
        pending[id] = answer
        try {
            send(name, body + ("id" to id))
            return answer.await()
        } finally {
            pending.remove(id)
        }
    }

    /** JavaScript's answer to the request with [id]: a frame, nothing, or an error. */
    fun reply(id: Int, frame: ByteArray?, error: String?) {
        val answer = pending[id] ?: return
        if (error != null) answer.completeExceptionally(McuMgrException(error)) else answer.complete(frame)
    }

    override fun connect(callback: McuMgrTransport.ConnectionCallback?) {
        scope.launch {
            try {
                request("connect", emptyMap())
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
        send("release", emptyMap())
        pending.values.forEach { it.completeExceptionally(McuMgrException("The transport was released.")) }
    }

    /** JavaScript reports that the session's connection closed. The library's reset step waits for this. */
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
