// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect

import com.stonygrey.blueconnect.secure.ClientEndorsement
import com.stonygrey.blueconnect.secure.LinkIdentity
import com.stonygrey.blueconnect.secure.LinkSecurity
import com.stonygrey.blueconnect.secure.SecureLink
import com.stonygrey.blueconnect.verdigris.VerdigrisPeripheral
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import verdigris.Verdigris

/** The initiator against Torann's responder over the loopback pipe. */
class SecureLinkTest {
    @Test
    fun unpinnedInitiatorRunsXxAndLearnsTheDeviceKey() = runBlocking {
        val (app, dev) = LoopbackPipe.pair(20)
        val device = FakeDevice(dev)
        device.start()
        try {
            val link = SecureLink(app, VerdigrisPeripheral.MAX_FRAME, LinkSecurity(LinkIdentity.generate(), null))
            link.establish()
            assertArrayEquals(device.identity.publicKey, link.remoteStaticKey)
            // One sealed round trip so that the device has consumed message 3.
            val request = Verdigris.Request.newBuilder().setId(1).setGetSerialNumber(Verdigris.GetSerialNumberRequest.getDefaultInstance()).build()
            link.send(request.toByteArray())
            link.receive()
            assertEquals("XX", device.observedPattern)
            assertEquals(listOf(32, 96, 64), device.observedHandshakeLengths)
        } finally {
            device.stop()
        }
    }

    private fun endorsement(publicKey: ByteArray): ByteArray =
        byteArrayOf(ClientEndorsement.VERSION) + publicKey + ByteArray(ClientEndorsement.SIGNATURE_LENGTH) { 0xA5.toByte() }

    private suspend fun roundTrip(link: SecureLink) {
        val request = Verdigris.Request.newBuilder().setId(1).setGetSerialNumber(Verdigris.GetSerialNumberRequest.getDefaultInstance()).build()
        link.send(request.toByteArray())
        link.receive()
    }

    /**
     * An unpinned initiator with an endorsement sends it as the payload of
     * XX message 3, which is then 161 bytes.
     */
    @Test
    fun anEndorsementIsSentInXxMessage3() = runBlocking {
        val (app, dev) = LoopbackPipe.pair(20)
        val device = FakeDevice(dev)
        device.start()
        try {
            val identity = LinkIdentity.generate()
            val blob = endorsement(identity.publicKey)
            assertEquals(true, ClientEndorsement.isBlob(blob, identity.publicKey))
            val link = SecureLink(app, VerdigrisPeripheral.MAX_FRAME, LinkSecurity(identity, null, blob))
            link.establish()
            roundTrip(link)
            assertArrayEquals(blob, device.observedMessage3Payload)
            assertEquals(listOf(32, 96, SecureLink.HANDSHAKE_MESSAGE_3_ENDORSED_LENGTH), device.observedHandshakeLengths)
            assertEquals(161, SecureLink.HANDSHAKE_MESSAGE_3_ENDORSED_LENGTH)
        } finally {
            device.stop()
        }
    }

    /** A stored value that does not have the endorsement layout is not sent. */
    @Test
    fun aMalformedEndorsementIsNotSent() = runBlocking {
        val (app, dev) = LoopbackPipe.pair(20)
        val device = FakeDevice(dev)
        device.start()
        try {
            val link = SecureLink(app, VerdigrisPeripheral.MAX_FRAME, LinkSecurity(LinkIdentity.generate(), null, ByteArray(40)))
            link.establish()
            roundTrip(link)
            assertArrayEquals(SecureLink.HANDSHAKE_PAYLOAD, device.observedMessage3Payload)
        } finally {
            device.stop()
        }
    }

    /** IK has no message 3, so a pinned initiator does not send its endorsement. */
    @Test
    fun aPinnedInitiatorDoesNotSendItsEndorsement() = runBlocking {
        val (app, dev) = LoopbackPipe.pair(20)
        val device = FakeDevice(dev)
        device.start()
        try {
            val identity = LinkIdentity.generate()
            val link = SecureLink(app, VerdigrisPeripheral.MAX_FRAME, LinkSecurity(identity, device.identity.publicKey, endorsement(identity.publicKey)))
            link.establish()
            assertEquals(listOf(96, 48), device.observedHandshakeLengths)
            assertEquals(null, device.observedMessage3Payload)
        } finally {
            device.stop()
        }
    }

    @Test
    fun anEndorsementForAnotherKeyIsNotOneForThisKey() {
        val blob = endorsement(LinkIdentity.generate().publicKey)
        assertEquals(true, ClientEndorsement.isBlob(blob))
        assertEquals(false, ClientEndorsement.isBlob(blob, LinkIdentity.generate().publicKey))
    }

    @Test
    fun pinnedInitiatorRunsIk() = runBlocking {
        val (app, dev) = LoopbackPipe.pair(20)
        val device = FakeDevice(dev)
        device.start()
        try {
            val link = SecureLink(app, VerdigrisPeripheral.MAX_FRAME, LinkSecurity(LinkIdentity.generate(), device.identity.publicKey))
            link.establish()
            assertArrayEquals(device.identity.publicKey, link.remoteStaticKey)
            assertEquals("IK", device.observedPattern)
            assertEquals(listOf(96, 48), device.observedHandshakeLengths)
        } finally {
            device.stop()
        }
    }

    @Test
    fun sealedMessagesRoundTrip() = runBlocking {
        val (app, dev) = LoopbackPipe.pair(20)
        val device = FakeDevice(dev)
        device.start()
        try {
            val link = SecureLink(app, VerdigrisPeripheral.MAX_FRAME, LinkSecurity(LinkIdentity.generate(), null))
            val request = Verdigris.Request.newBuilder().setId(7)
                .setEcho(Verdigris.EchoRequest.newBuilder().setPayload(com.google.protobuf.ByteString.copyFrom(payload(300)))).build()
            link.send(request.toByteArray())
            val reply = Verdigris.Response.parseFrom(link.receive())
            assertEquals(7, reply.id)
            assertArrayEquals(payload(300), reply.echo.payload.toByteArray())
        } finally {
            device.stop()
        }
    }

    @Test
    fun sendAfterCloseIsRejected() = runBlocking {
        val (app, _) = LoopbackPipe.pair(20)
        val link = SecureLink(app, VerdigrisPeripheral.MAX_FRAME, LinkSecurity(LinkIdentity.generate(), null))
        link.close()
        assertThrows(IllegalStateException::class.java) { runBlocking { link.send(byteArrayOf(1)) } }
        Unit
    }

    @Test
    fun identityDerivesThePublicKey() {
        val identity = LinkIdentity.generate()
        val again = LinkIdentity(identity.privateKey)
        assertArrayEquals(identity.publicKey, again.publicKey)
        assertEquals(32, identity.publicKey.size)
        assertThrows(IllegalArgumentException::class.java) { LinkIdentity(ByteArray(31)) }
    }
}
