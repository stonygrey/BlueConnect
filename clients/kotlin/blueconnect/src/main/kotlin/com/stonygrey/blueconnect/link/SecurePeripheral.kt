// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.link

import com.google.protobuf.ByteString
import com.google.protobuf.InvalidProtocolBufferException
import com.stonygrey.blueconnect.abstractions.BlePeripheral
import com.stonygrey.blueconnect.abstractions.BleTimeoutException
import com.stonygrey.blueconnect.abstractions.BleTransportException
import com.stonygrey.blueconnect.abstractions.BlueConnectException
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.abstractions.ConnectionState
import com.stonygrey.blueconnect.core.IoLog
import com.stonygrey.blueconnect.secure.LinkProtocol
import com.stonygrey.blueconnect.secure.LinkSecurity
import com.stonygrey.blueconnect.secure.SecureLink
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.firstOrNull
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import link.Link

/** The privilege tier a registration grants. */
enum class Privilege(internal val proto: Link.Privilege) {
    LOW(Link.Privilege.PRIVILEGE_LOW),
    HIGH(Link.Privilege.PRIVILEGE_HIGH),
}

/** The device answered a command with a status other than OK. */
class CommandException(val status: Link.Status, detail: String?) :
    BlueConnectException("The device rejected the request: ${status.name}${if (detail.isNullOrEmpty()) "" else " ($detail)"}") {
    val detail: String? = detail?.takeIf { it.isNotEmpty() }
}

/**
 * The link commands of `proto/link.proto` over a secure link, and [send] for
 * the application's own commands. One command runs at a time. Each request
 * has a new id, and the response with that id is awaited for
 * [BlueConnectOptions.commandTimeout].
 */
class SecurePeripheral(
    val peripheral: BlePeripheral,
    options: BlueConnectOptions,
    security: LinkSecurity,
) {
    companion object {
        /**
         * Cap on a reassembled GATT message. The value is arbitrary and specific to this
         * implementation; it is not negotiated, so it must equal the firmware's `SEG_MAX_MESSAGE`
         * and the two should be kept in sync.
         */
        const val MAX_FRAME = 2304
        const val MAX_ENCODED_REQUEST = MAX_FRAME - 1 - LinkProtocol.TAG_LENGTH

        /**
         * Longer than the firmware's 30 s registration window (`REGISTRATION_WINDOW_SECONDS`), an arbitrary
         * implementation value. The two should be kept in sync, so that the app is still waiting
         * when the device answers at the end of the window.
         */
        val REGISTER_TIMEOUT: Duration = 40.seconds

        /** The longest MCUmgr frame the device accepts or returns (`DFU_FRAME_MAX` in dfu.h). */
        const val MAX_MCUMGR_FRAME = 2048

        /**
         * Longer than the 30 s the firmware waits for MCUmgr's reply (`DFU_REPLY_SECONDS` in
         * dfu.c), so that the app is still waiting when the device reports that MCUmgr did not
         * reply.
         */
        val MCUMGR_TIMEOUT: Duration = 40.seconds

        /**
         * How long [close] waits, from the moment it sends `Close`, for the device to disconnect.
         * The firmware disconnects `CLOSE_DELAY_MS` (gatt_service.c) after its response.
         */
        val CLOSE_TIMEOUT: Duration = 1.seconds
    }

    private val link = SecureLink(peripheral, MAX_FRAME, security, options.logPlaintext)
    private val commandTimeout = options.commandTimeout
    private val gate = Mutex()
    private var nextId = 0
    private var closed = false

    /** The device's proven static key once a session has been established. */
    val remoteStaticKey: ByteArray? get() = link.remoteStaticKey

    /** Runs the Noise handshake now. Without this call, the first command after connecting runs it. */
    suspend fun establish() {
        check(!closed) { "The peripheral has been closed." }
        gate.withLock { link.establish() }
    }

    /**
     * Sends one application request and returns the device's response. [request] is an encoded
     * `Request` of the application's .proto file, and the return value is an encoded `Response`
     * of that file. This class does not decode either one. It adds the request id in front of the
     * request, and reads the id, status and detail from the response. Those are fields 1 to 3,
     * which the application's file reserves along with 100 to 199.
     */
    suspend fun send(request: ByteArray): ByteArray = exchange(request, commandTimeout).second

    /** Arms the device's 30 s registration window for [privilege] and waits for the button. Returns the device key to pin. */
    suspend fun register(privilege: Privilege): ByteArray {
        invoke(request { registerClient = Link.RegisterRequest.newBuilder().setPrivilege(privilege.proto).build() }, Link.Response.ResultCase.ACK, REGISTER_TIMEOUT)
        return link.remoteStaticKey!!
    }

    suspend fun unregister() {
        invoke(request { unregisterClient = Link.UnregisterRequest.getDefaultInstance() }, Link.Response.ResultCase.ACK)
    }

    suspend fun enroll(clientPublicKey: ByteArray) {
        invoke(request { enroll = Link.EnrollRequest.newBuilder().setClientPublicKey(ByteString.copyFrom(clientPublicKey)).build() }, Link.Response.ResultCase.ACK)
    }

    /**
     * Sends one MCUmgr frame (an SMP header and its CBOR body) and returns the frame MCUmgr on
     * the device replies with. Needs a high privilege session.
     */
    suspend fun mcuMgr(frame: ByteArray): ByteArray {
        require(frame.size <= MAX_MCUMGR_FRAME) { "An MCUmgr frame is at most $MAX_MCUMGR_FRAME bytes." }
        return invoke(
            request { mcumgr = Link.McuMgrRequest.newBuilder().setFrame(ByteString.copyFrom(frame)).build() },
            Link.Response.ResultCase.MCUMGR,
            MCUMGR_TIMEOUT,
        ).mcumgr.frame.toByteArray()
    }

    /**
     * Ends the session and releases the peripheral. When the peripheral is connected and the
     * handshake has run, `Close` is the last request of the session, and the device disconnects
     * after it has answered. A phone reports that disconnection at once. After its own
     * disconnect call, Android keeps the radio link up for some seconds, and the device does
     * not advertise in that time.
     *
     * [BlePeripheral.close] then disconnects from this side if the device has not done so
     * within [CLOSE_TIMEOUT], or has refused the request, as firmware without `Close` does. No
     * `Close` is sent while another coroutine has a command in flight.
     *
     * Callers reach this from a `finally` block, so it runs to its end in a cancelled coroutine.
     */
    suspend fun close() {
        if (closed) return
        closed = true
        withContext(NonCancellable) {
            if (peripheral.isConnected && link.isEstablished && gate.tryLock()) {
                try {
                    requestClose()
                } finally {
                    gate.unlock()
                }
            }
            link.close()
            peripheral.close()
        }
    }

    /**
     * Sends `Close` and waits for the device to disconnect. The wait ends early when the device
     * refuses the request or the request fails. The device can disconnect before its response
     * has reached the phone, and the request then fails or stays unanswered, so the response and
     * the disconnection are awaited together.
     */
    private suspend fun requestClose() {
        val id = ++nextId
        val body = request { this.id = id; close = Link.CloseRequest.getDefaultInstance() }.toByteArray()
        val disconnected = withTimeoutOrNull(CLOSE_TIMEOUT) {
            coroutineScope {
                // The collector subscribes before the request is written, so the
                // disconnection is not missed.
                val disconnection = async(start = CoroutineStart.UNDISPATCHED) {
                    peripheral.states.firstOrNull { it == ConnectionState.DISCONNECTED } != null
                }
                val response = async { runCatching { receive(id, body) } }
                val result = select {
                    disconnection.onAwait { it }
                    response.onAwait { answer ->
                        val failure = answer.exceptionOrNull()
                        when {
                            failure == null -> disconnection.await()
                            !peripheral.isConnected -> true
                            else -> {
                                IoLog.debug("Close failed (${failure.message}).")
                                false
                            }
                        }
                    }
                }
                coroutineContext.cancelChildren()
                result
            }
        }
        if (disconnected != true) IoLog.debug("The device did not disconnect after Close. Disconnecting from this side.")
    }

    private inline fun request(block: Link.Request.Builder.() -> Unit): Link.Request =
        Link.Request.newBuilder().apply(block).build()

    private suspend fun invoke(request: Link.Request, expected: Link.Response.ResultCase, timeout: Duration = commandTimeout): Link.Response {
        val response = exchange(request.toByteArray(), timeout).first
        if (response.resultCase != expected) {
            throw BleTransportException("The response carried ${response.resultCase} where $expected was expected.")
        }
        return response
    }

    /**
     * Sends [request] with the next request id in front of it, and returns the response with that
     * id, decoded as a link response and as received. A field that `link.proto` does not define
     * is skipped by the decoder, so an application's result does not stop it.
     */
    private suspend fun exchange(request: ByteArray, timeout: Duration): Pair<Link.Response, ByteArray> {
        check(!closed) { "The peripheral has been closed." }
        gate.withLock {
            val id = ++nextId
            val body = Link.Request.newBuilder().setId(id).build().toByteArray() + request
            check(body.size <= MAX_ENCODED_REQUEST) {
                "Encoded request is ${body.size} bytes; the maximum is $MAX_ENCODED_REQUEST (type + AEAD tag must fit under $MAX_FRAME)."
            }
            return withTimeoutOrNull(timeout) { receive(id, body) }
                ?: throw BleTimeoutException("The command timed out after ${timeout.inWholeSeconds}s.")
        }
    }

    private suspend fun receive(id: Int, body: ByteArray): Pair<Link.Response, ByteArray> {
        link.send(body)
        while (true) {
            val raw = link.receive()
            val response =
                try {
                    Link.Response.parseFrom(raw)
                } catch (e: InvalidProtocolBufferException) {
                    throw BleTransportException("Undecodable frame; the stream is desynchronized.", e)
                }
            if (response.id != id) {
                IoLog.debug("Dropping stale response ${response.id} while awaiting $id.")
                continue
            }
            if (response.status != Link.Status.STATUS_OK) {
                throw CommandException(response.status, response.detail)
            }
            return response to raw
        }
    }
}
