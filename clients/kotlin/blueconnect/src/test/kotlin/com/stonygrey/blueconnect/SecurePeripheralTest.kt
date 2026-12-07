// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect

import com.google.protobuf.ByteString
import com.stonygrey.blueconnect.abstractions.BleTimeoutException
import com.stonygrey.blueconnect.abstractions.BleTransportException
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.secure.LinkIdentity
import com.stonygrey.blueconnect.secure.LinkSecurity
import com.stonygrey.blueconnect.link.CommandException
import com.stonygrey.blueconnect.link.Privilege
import com.stonygrey.blueconnect.link.SecurePeripheral
import java.io.ByteArrayOutputStream
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.measureTime
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import link.Link

/** Commands against the in-process device: id matching, status mapping, stale responses, result-type checks, and the command timeout. */
class SecurePeripheralTest {
    private fun makePair(
        commandTimeout: Duration = 5.seconds,
        handler: (Link.Request, ByteArray) -> List<ByteArray> = FakeDevice::echoHandler,
    ): Pair<SecurePeripheral, FakeDevice> {
        val (app, dev) = LoopbackPipe.pair(20)
        val device = FakeDevice(dev, handler = handler)
        device.start()
        val peripheral = SecurePeripheral(app, BlueConnectOptions(commandTimeout = commandTimeout), LinkSecurity(LinkIdentity.generate(), null))
        return peripheral to device
    }

    /**
     * A session whose device answers `Close` with [answer]. [onClose] is called with the app's
     * end of the pipe before the answer is written. [seen] receives the command of every request.
     */
    private fun makeClosingPair(
        seen: MutableList<Link.Request.OpCase>,
        answer: (Link.Request) -> Link.Response.Builder = { response(it.id).setAck(Link.AckResponse.getDefaultInstance()) },
        onClose: (LoopbackPipe) -> Unit,
    ): Triple<SecurePeripheral, FakeDevice, LoopbackPipe> {
        val (app, dev) = LoopbackPipe.pair(20)
        val device = FakeDevice(dev) { request, raw ->
            seen.add(request.opCase)
            if (request.opCase == Link.Request.OpCase.CLOSE) {
                listOf(answer(request).build().toByteArray()).also { onClose(app) }
            } else {
                FakeDevice.echoHandler(request, raw)
            }
        }
        device.start()
        return Triple(SecurePeripheral(app, BlueConnectOptions(), LinkSecurity(LinkIdentity.generate(), null)), device, app)
    }

    /**
     * An application request with one field: number 4, holding [content]. The library does not
     * decode it, so the content is not a message.
     */
    private fun applicationRequest(content: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(0x22)
        var length = content.size
        while (length >= 0x80) {
            out.write((length and 0x7F) or 0x80)
            length = length ushr 7
        }
        out.write(length)
        out.write(content)
        return out.toByteArray()
    }

    private fun response(id: Int, status: Link.Status = Link.Status.STATUS_OK): Link.Response.Builder =
        Link.Response.newBuilder().setId(id).setStatus(status)

    @Test
    fun anApplicationRequestRoundTripsThroughTheSecureLink() = runBlocking {
        val (peripheral, device) = makePair()
        try {
            val request = applicationRequest(payload(1536))
            val reply = peripheral.send(request)
            // The device's id and status are in front of the application's fields.
            assertArrayEquals(request, reply.copyOfRange(reply.size - request.size, reply.size))
            assertEquals(Link.Status.STATUS_OK, Link.Response.parseFrom(reply).status)
            assertArrayEquals(device.identity.publicKey, peripheral.remoteStaticKey)
        } finally {
            device.stop()
        }
    }

    @Test
    fun establishRunsTheHandshakeBeforeACommand() = runBlocking {
        val (peripheral, device) = makePair()
        try {
            peripheral.establish()
            assertArrayEquals(device.identity.publicKey, peripheral.remoteStaticKey)
        } finally {
            device.stop()
        }
    }

    @Test
    fun requestIdsIncrementAndTheReplyIsMatched() = runBlocking {
        val seen = CopyOnWriteArrayList<Int>()
        val (peripheral, device) = makePair { request, raw ->
            seen.add(request.id)
            FakeDevice.echoHandler(request, raw)
        }
        try {
            peripheral.send(applicationRequest(byteArrayOf(1)))
            peripheral.unregister()
            assertEquals(listOf(1, 2), seen.toList())
        } finally {
            device.stop()
        }
    }

    @Test
    fun statusOtherThanOkBecomesCommandException() = runBlocking {
        val (peripheral, device) = makePair { request, _ ->
            listOf(response(request.id, Link.Status.STATUS_PERMISSION_DENIED).setDetail("high privilege required").build().toByteArray())
        }
        try {
            peripheral.send(applicationRequest(byteArrayOf(1)))
            fail("expected CommandException")
        } catch (e: CommandException) {
            assertEquals(Link.Status.STATUS_PERMISSION_DENIED, e.status)
            assertEquals("high privilege required", e.detail)
            assertEquals("The device rejected the request: STATUS_PERMISSION_DENIED (high privilege required)", e.message)
        } finally {
            device.stop()
        }
    }

    @Test
    fun staleResponsesAreDropped() = runBlocking {
        fun frame(text: String) = Link.McuMgrResponse.newBuilder().setFrame(ByteString.copyFromUtf8(text))
        val (peripheral, device) = makePair { request, _ ->
            listOf(
                response(request.id + 100).setMcumgr(frame("stale")).build().toByteArray(),
                response(request.id).setMcumgr(frame("real")).build().toByteArray(),
            )
        }
        try {
            assertArrayEquals("real".toByteArray(), peripheral.mcuMgr(byteArrayOf(0)))
        } finally {
            device.stop()
        }
    }

    @Test
    fun wrongResultTypeIsATransportError() = runBlocking {
        val (peripheral, device) = makePair { request, _ ->
            listOf(response(request.id).setAck(Link.AckResponse.getDefaultInstance()).build().toByteArray())
        }
        try {
            peripheral.mcuMgr(byteArrayOf(0))
            fail("expected BleTransportException")
        } catch (e: BleTransportException) {
            assertTrue(e.message!!.contains("where MCUMGR was expected"))
        } finally {
            device.stop()
        }
    }

    @Test
    fun commandTimesOutWhenTheDeviceIsSilent() = runBlocking {
        val (peripheral, device) = makePair(commandTimeout = 200.milliseconds) { _, _ -> emptyList() }
        try {
            peripheral.unregister()
            fail("expected BleTimeoutException")
        } catch (e: BleTimeoutException) {
            assertTrue(e.message!!.contains("timed out after 0s"))
        } finally {
            device.stop()
        }
    }

    @Test
    fun registerReturnsTheDeviceKey() = runBlocking {
        val (peripheral, device) = makePair()
        try {
            assertArrayEquals(device.identity.publicKey, peripheral.register(Privilege.HIGH))
        } finally {
            device.stop()
        }
    }

    @Test
    fun closeSendsCloseLastAndReturnsWhenTheDeviceDisconnects() = runBlocking {
        val seen = CopyOnWriteArrayList<Link.Request.OpCase>()
        val (peripheral, device, pipe) = makeClosingPair(seen) { it.dropped() }
        try {
            peripheral.unregister()
            val elapsed = measureTime { peripheral.close() }
            assertEquals(listOf(Link.Request.OpCase.UNREGISTER_CLIENT, Link.Request.OpCase.CLOSE), seen.toList())
            // The device had disconnected, so the pipe was not connected when it was closed.
            assertEquals(false, pipe.connectedAtClose)
            assertTrue("close took $elapsed", elapsed < SecurePeripheral.CLOSE_TIMEOUT)
        } finally {
            device.stop()
        }
    }

    @Test
    fun closeReturnsWhenTheDisconnectionFailsTheRequest() = runBlocking {
        val seen = CopyOnWriteArrayList<Link.Request.OpCase>()
        val (peripheral, device, pipe) = makeClosingPair(seen) { it.droppedDuringRead() }
        try {
            peripheral.establish()
            val elapsed = measureTime { peripheral.close() }
            assertEquals(false, pipe.connectedAtClose)
            assertTrue("close took $elapsed", elapsed < SecurePeripheral.CLOSE_TIMEOUT)
        } finally {
            device.stop()
        }
    }

    @Test
    fun closeDoesNotWaitWhenTheDeviceRefusesClose() = runBlocking {
        val seen = CopyOnWriteArrayList<Link.Request.OpCase>()
        val (peripheral, device, pipe) = makeClosingPair(seen, answer = { response(it.id, Link.Status.STATUS_UNKNOWN_OP) }) {}
        try {
            peripheral.establish()
            val elapsed = measureTime { peripheral.close() }
            assertEquals(listOf(Link.Request.OpCase.CLOSE), seen.toList())
            assertEquals(true, pipe.connectedAtClose)
            assertTrue("close took $elapsed", elapsed < SecurePeripheral.CLOSE_TIMEOUT)
        } finally {
            device.stop()
        }
    }

    @Test
    fun closeWaitsForTheTimeoutWhenTheDeviceStaysConnected() = runBlocking {
        val seen = CopyOnWriteArrayList<Link.Request.OpCase>()
        val (peripheral, device, pipe) = makeClosingPair(seen) {}
        try {
            peripheral.establish()
            val elapsed = measureTime { peripheral.close() }
            assertEquals(true, pipe.connectedAtClose)
            assertTrue("close took $elapsed", elapsed >= SecurePeripheral.CLOSE_TIMEOUT)
        } finally {
            device.stop()
        }
    }

    @Test
    fun closeSendsNothingBeforeTheHandshake() = runBlocking {
        val seen = CopyOnWriteArrayList<Link.Request.OpCase>()
        val (peripheral, device, pipe) = makeClosingPair(seen) {}
        try {
            peripheral.close()
            assertEquals(true, pipe.connectedAtClose)
            assertTrue(seen.isEmpty())
            assertTrue(device.observedHandshakeLengths.isEmpty())
        } finally {
            device.stop()
        }
    }

    @Test
    fun closeRunsInACancelledCoroutine() = runBlocking {
        val seen = CopyOnWriteArrayList<Link.Request.OpCase>()
        val (peripheral, device, pipe) = makeClosingPair(seen) { it.dropped() }
        try {
            peripheral.establish()
            val session = launch {
                try {
                    awaitCancellation()
                } finally {
                    peripheral.close()
                }
            }
            yield()
            session.cancelAndJoin()
            assertEquals(listOf(Link.Request.OpCase.CLOSE), seen.toList())
            assertEquals(false, pipe.connectedAtClose)
        } finally {
            device.stop()
        }
    }

    @Test
    fun oversizeRequestIsRejectedBeforeSending() = runBlocking {
        val (peripheral, device) = makePair()
        try {
            peripheral.send(ByteArray(SecurePeripheral.MAX_ENCODED_REQUEST))
            fail("expected IllegalStateException")
        } catch (e: IllegalStateException) {
            assertTrue(e.message!!.contains("Encoded request"))
        } finally {
            device.stop()
        }
    }
}
