// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect

import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.core.IoLog
import com.stonygrey.blueconnect.link.SecurePeripheral
import com.stonygrey.blueconnect.secure.LinkIdentity
import com.stonygrey.blueconnect.secure.LinkProtocol
import com.stonygrey.blueconnect.secure.LinkSecurity
import java.time.Instant
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.flow.transformWhile
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The `plain` line, and [IoLog.lines], collected while a session runs against
 * the in-process device. The device's `SegmentLink` logs to the same flow, so
 * a test reads the `message` and `plain` lines, which only the central's
 * `SecureLink` logs.
 */
class IoLogTest {
    /** Field 4 of an application request, holding two bytes. */
    private val request = byteArrayOf(0x22, 0x02, 0x68, 0x69)

    private fun makePair(options: BlueConnectOptions): Pair<SecurePeripheral, FakeDevice> {
        val (app, dev) = LoopbackPipe.pair(20)
        val device = FakeDevice(dev)
        device.start()
        return SecurePeripheral(app, options, LinkSecurity(LinkIdentity.generate(), null)) to device
    }

    /**
     * Runs [body] and returns the lines logged from the start of the call up
     * to the line that is number [count] of those [isLast] accepts.
     */
    private suspend fun linesUntil(count: Int, isLast: (String) -> Boolean, body: suspend () -> Unit): List<IoLog.Line> = coroutineScope {
        var seen = 0
        // Undispatched, so that the collector is subscribed before the body runs.
        val lines: Deferred<List<IoLog.Line>> = async(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) {
            IoLog.lines.transformWhile { line ->
                emit(line)
                if (isLast(line.text)) seen++
                seen < count
            }.toList()
        }
        body()
        withTimeout(5.seconds) { lines.await() }
    }

    /** The `message` lines of sealed frames and the `plain` lines, which are the lines of the requests and responses. */
    private fun exchanged(lines: List<IoLog.Line>): List<String> = lines.map { it.text }.filter { " plain " in it || " type=02 " in it }

    @Test
    fun thePlainLineHasTheDirectionTheLengthAndUppercaseHex() {
        assertEquals("_BLE_IO plain write len=3 hex=0801AB", IoLog.plain("write", byteArrayOf(0x08, 0x01, 0xAB.toByte())))
        assertEquals("_BLE_IO plain read len=0 hex=", IoLog.plain("read", ByteArray(0)))
    }

    @Test
    fun logPlaintextIsOnByDefault() {
        assertTrue(BlueConnectOptions().logPlaintext)
    }

    @Test
    fun aSessionCreatedWithLogPlaintextLogsEachRequestAndResponse() = runBlocking {
        val (peripheral, device) = makePair(BlueConnectOptions(logPlaintext = true))
        try {
            val before = Instant.now()
            var reply = ByteArray(0)
            val lines = linesUntil(1, { it.startsWith("_BLE_IO plain read") }) { reply = peripheral.send(request) }
            val after = Instant.now()

            // The request id 1 is in front of the request.
            val sent = byteArrayOf(0x08, 0x01) + request
            val texts = exchanged(lines)
            assertEquals(4, texts.size)
            assertEquals(IoLog.plain("write", sent), texts[0])
            assertTrue(texts[1].startsWith("_BLE_IO message write type=02 len=${1 + sent.size + LinkProtocol.TAG_LENGTH} "))
            assertTrue(texts[2].startsWith("_BLE_IO message read type=02 len=${1 + reply.size + LinkProtocol.TAG_LENGTH} "))
            assertEquals(IoLog.plain("read", reply), texts[3])
            // The sealed frame does not hold the request as it was sent.
            assertFalse(IoLog.hex(sent) in texts[1])

            // The handshake has message lines and no plain line.
            assertEquals(3, lines.count { " message " in it.text && " type=01 " in it.text })
            assertTrue(lines.any { it.text.startsWith("_BLE_IO segment write ") })
            assertTrue(lines.any { it.text.startsWith("_BLE_IO segment read ") })
            assertTrue(lines.all { it.time >= before && it.time <= after })
            assertEquals(lines.map { it.time }.sorted(), lines.map { it.time })
        } finally {
            device.stop()
        }
    }

    @Test
    fun aSessionCreatedWithLogPlaintextFalseLogsNoPlainLine() = runBlocking {
        val (peripheral, device) = makePair(BlueConnectOptions(logPlaintext = false))
        try {
            val lines = linesUntil(2, { it.startsWith("_BLE_IO message read type=02") }) {
                peripheral.send(request)
                peripheral.unregister()
            }
            val texts = exchanged(lines)
            assertEquals(4, texts.size)
            assertTrue(texts.all { " message " in it })
        } finally {
            device.stop()
        }
    }

    @Test
    fun aLineThatIsNotAnIoLineIsNotEmitted() = runBlocking {
        val (peripheral, device) = makePair(BlueConnectOptions(logPlaintext = true))
        try {
            // SecureLink logs "Secure link established" to the sink when the handshake ends.
            val lines = linesUntil(1, { it.startsWith("_BLE_IO plain read") }) { peripheral.send(request) }
            assertTrue(lines.all { it.text.startsWith("_BLE_IO ") })
        } finally {
            device.stop()
        }
    }
}
