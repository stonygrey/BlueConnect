// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect

import com.stonygrey.blueconnect.core.SegmentLink
import com.stonygrey.blueconnect.secure.ClientEndorsement
import com.stonygrey.blueconnect.secure.FrameType
import com.stonygrey.blueconnect.secure.LinkIdentity
import com.stonygrey.blueconnect.secure.LinkProtocol
import com.stonygrey.blueconnect.secure.SecureLink
import com.stonygrey.blueconnect.link.SecurePeripheral
import com.stonygrey.torann.Transport
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import link.Link

/**
 * A responder on the far end of a [LoopbackPipe]. It runs Torann's
 * responder side of the handshake, XX or IK by the length of message 1, and
 * answers each sealed request through [handler]. It checks the lengths and the
 * empty payload as the firmware does.
 */
class FakeDevice(
    private val pipe: LoopbackPipe,
    val identity: LinkIdentity = LinkIdentity.generate(),
    /**
     * Answers one request. The second argument is the request as it was received, which an
     * application request needs, because `Link.Request` decodes only the id of one. Each element
     * returned is one encoded response.
     */
    private val handler: (Link.Request, ByteArray) -> List<ByteArray> = ::echoHandler,
) {
    private val scope = CoroutineScope(Dispatchers.Default + SupervisorJob())
    private val lock = Any()
    private val lengths = ArrayList<Int>()
    private var pattern = ""
    private var message3Payload: ByteArray? = null

    /** The lengths of the handshake messages, in order, as the device saw them. */
    val observedHandshakeLengths: List<Int> get() = synchronized(lock) { lengths.toList() }

    val observedPattern: String get() = synchronized(lock) { pattern }

    /** The payload of XX message 3, which is the single byte or an endorsement. */
    val observedMessage3Payload: ByteArray? get() = synchronized(lock) { message3Payload }

    fun start() {
        scope.launch { serve() }
    }

    fun stop() {
        scope.cancel()
    }

    companion object {
        /**
         * Acknowledges the link commands, returns an MCUmgr frame as it was sent, and answers an
         * application request with the request's own fields, so that a test reads back what it
         * sent.
         */
        fun echoHandler(request: Link.Request, raw: ByteArray): List<ByteArray> {
            val response = Link.Response.newBuilder().setId(request.id).setStatus(Link.Status.STATUS_OK)
            when (request.opCase) {
                Link.Request.OpCase.REGISTER_CLIENT, Link.Request.OpCase.UNREGISTER_CLIENT, Link.Request.OpCase.ENROLL, Link.Request.OpCase.CLOSE ->
                    response.setAck(Link.AckResponse.getDefaultInstance())
                Link.Request.OpCase.MCUMGR -> response.setMcumgr(Link.McuMgrResponse.newBuilder().setFrame(request.mcumgr.frame))
                else -> {
                    val prefix = Link.Request.newBuilder().setId(request.id).build().toByteArray().size
                    return listOf(response.build().toByteArray() + raw.copyOfRange(prefix, raw.size))
                }
            }
            return listOf(response.build().toByteArray())
        }
    }

    private suspend fun serve() {
        val segments = SegmentLink(pipe, SecurePeripheral.MAX_FRAME)
        LinkProtocol.xx.createKeyPair(identity.privateKey).use { keyPair ->
            while (scope.isActive) {
                val (type, message1) = FrameType.split(segments.read())
                if (type != FrameType.HANDSHAKE) continue
                record(message1.size)
                val transport: Transport
                if (message1.size == SecureLink.IK_HANDSHAKE_MESSAGE_1_LENGTH) {
                    setPattern("IK")
                    val handshake = LinkProtocol.ik.createHandshake(initiator = false, prologue = SecureLink.PROLOGUE, localStatic = keyPair)
                    try {
                        val read1 = handshake.readMessage(message1)
                        check(read1.payload.contentEquals(SecureLink.HANDSHAKE_PAYLOAD)) { "IK message 1 payload" }
                        val write2 = handshake.writeMessage(SecureLink.HANDSHAKE_PAYLOAD)
                        record(write2.message.size)
                        segments.write(FrameType.bundle(FrameType.HANDSHAKE, write2.message))
                        transport = write2.transport!!
                    } finally {
                        handshake.close()
                    }
                } else {
                    setPattern("XX")
                    check(message1.size == SecureLink.HANDSHAKE_MESSAGE_1_LENGTH) { "XX message 1 length" }
                    val handshake = LinkProtocol.xx.createHandshake(initiator = false, prologue = SecureLink.PROLOGUE, localStatic = keyPair)
                    try {
                        handshake.readMessage(message1)
                        val write2 = handshake.writeMessage(SecureLink.HANDSHAKE_PAYLOAD)
                        record(write2.message.size)
                        segments.write(FrameType.bundle(FrameType.HANDSHAKE, write2.message))
                        val (type3, message3) = FrameType.split(segments.read())
                        check(type3 == FrameType.HANDSHAKE) { "XX message 3 type" }
                        record(message3.size)
                        val read3 = handshake.readMessage(message3)
                        // A device without a CA root accepts a well-formed
                        // endorsement and ignores it.
                        check(read3.payload.contentEquals(SecureLink.HANDSHAKE_PAYLOAD) || ClientEndorsement.isBlob(read3.payload)) { "XX message 3 payload" }
                        synchronized(lock) { message3Payload = read3.payload }
                        transport = read3.transport!!
                    } finally {
                        handshake.close()
                    }
                }
                try {
                    // Sealed traffic until the next handshake message 1 supersedes the session.
                    while (scope.isActive) {
                        val (sealedType, sealed) = FrameType.split(segments.read())
                        if (sealedType == FrameType.HANDSHAKE) break
                        if (sealedType != FrameType.ENCRYPTED) continue
                        val plaintext = transport.readMessage(sealed)
                        for (response in handler(Link.Request.parseFrom(plaintext), plaintext)) {
                            segments.write(FrameType.bundle(FrameType.ENCRYPTED, transport.writeMessage(response)))
                        }
                    }
                } finally {
                    transport.close()
                }
            }
        }
    }

    private fun record(length: Int) = synchronized(lock) { lengths.add(length) }

    private fun setPattern(value: String) = synchronized(lock) { pattern = value }
}
