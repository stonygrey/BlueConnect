// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import com.stonygrey.zaffre.data.SelectedDevice
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.BleScanner
import com.stonygrey.blueconnect.abstractions.BleTransportException
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.link.SecurePeripheral
import com.stonygrey.zaffre.data.RegistrationRepository
import com.stonygrey.zaffre.data.Tier
import java.time.Instant
import kotlin.coroutines.cancellation.CancellationException
import kotlin.random.Random
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import no.nordicsemi.android.mcumgr.managers.DefaultManager

/** How one cycle of the soak loop ended. */
enum class SoakResult {
    /** The connection was made and MCUmgr's os echo returned the text it was sent. */
    PASSED,

    /** The cycle threw outside the command: while it looked the device up, connected, or closed the session. */
    CONNECTION_FAILED,

    /** The connection was made and MCUmgr's os echo failed or returned other text. */
    COMMAND_FAILED,
}

/**
 * One finished cycle of the soak loop. [cycle] counts from 1. [connectMs] is
 * null for a cycle that failed before its connection was made.
 */
data class SoakSample(val cycle: Int, val started: Instant, val connectMs: Double?, val result: SoakResult)

/**
 * The connect times of the cycles of a soak run whose connection was made.
 * [SoakLoop] adds a cycle's time when its connection is made and adds nothing
 * for a cycle that failed before it, so [averageMs] is the mean of the
 * connects only. The average is the total divided by the count, rather than
 * an average updated in place, so it does not depend on the order or the
 * number of earlier updates. An instance does not change. [add] returns the
 * next one.
 */
data class ConnectAverage(val count: Int = 0, val totalMs: Double = 0.0) {
    fun add(ms: Double): ConnectAverage = ConnectAverage(count + 1, totalMs + ms)

    /** The mean connect time in milliseconds, or null before the first connect. */
    val averageMs: Double? get() = if (count == 0) null else totalMs / count
}

data class LoopState(
    val isRunning: Boolean = false,
    val deviceName: String = "",
    val tests: Int = 0,
    val connectionFailures: Int = 0,
    val commandFailures: Int = 0,
    val minConnectMs: Double? = null,
    val avgConnectMs: Double? = null,
    val maxConnectMs: Double? = null,
    val startedMillis: Long? = null,
    val elapsedSeconds: Long = 0,
    /**
     * The finished cycles of the run, oldest first. The Soak test page draws
     * its graph from them and `SoakCsv` writes them to a file. They are kept
     * until the next run starts. A cycle that Stop interrupted is not in
     * [tests] and has no sample. The list is not capped: a run of a week at
     * one cycle every 4 seconds has about 150,000 samples. The list is the
     * last property because the loop publishes a state every second for
     * [elapsedSeconds], and `equals` then finds the difference in an earlier
     * property without comparing two lists.
     */
    val samples: List<SoakSample> = emptyList(),
)

/**
 * The soak test: connect, send MCUmgr's os echo, and close the session,
 * repeatedly, against the selected device. The device runs the `McuMgr` command only in
 * the high tier, so the loop needs the high-tier registration. Each cycle looks the
 * device up again, so the loop continues across address changes. Starting the
 * loop closes the session the user opened on the device's page, because each
 * cycle makes its own connection.
 */
class SoakLoop(
    private val scanner: BleScanner,
    private val options: StateFlow<BlueConnectOptions>,
    private val registrations: RegistrationRepository,
    private val selection: SelectedDevice,
    private val deviceSession: DeviceSession,
    private val toasts: Toasts,
    private val scope: CoroutineScope,
) {
    private val _state = MutableStateFlow(LoopState())
    val state: StateFlow<LoopState> = _state.asStateFlow()
    private var job: Job? = null
    private var ticker: Job? = null

    /** The connect times of the current run. It is read and replaced only by the loop's coroutine, and by [start] after [stop] has joined that coroutine. */
    private var connects = ConnectAverage()

    suspend fun start() {
        if (registrations.registration(selection.id, Tier.HIGH) == null) {
            toasts.error("The soak test needs the high tier registration.")
            return
        }
        stop()
        deviceSession.close()
        connects = ConnectAverage()
        _state.value = LoopState(isRunning = true, deviceName = selection.state.value?.name ?: "", startedMillis = System.currentTimeMillis())
        ticker = scope.launch {
            while (isActive) {
                delay(1.seconds)
                tick()
            }
        }
        job = scope.launch { loop() }
    }

    suspend fun stop() {
        job?.cancel()
        ticker?.cancel()
        job?.join()
        job = null
        ticker = null
        _state.update { it.copy(isRunning = false) }
    }

    private fun tick() {
        _state.update { s -> s.startedMillis?.let { s.copy(elapsedSeconds = (System.currentTimeMillis() - it) / 1000) } ?: s }
    }

    /**
     * Runs cycles until its coroutine is cancelled. The condition reads the
     * `Job` of the coroutine that runs the loop, from
     * `currentCoroutineContext()`. It cannot read [job]: `scope` dispatches to
     * `Dispatchers.Default`, so a worker thread can reach the condition
     * before the thread that called [start] has assigned the `Job` that
     * `launch` returned. A condition that reads [job] at that moment reads
     * null and ends the run before its first cycle. [stop] cancels this
     * `Job`, and cancelling `scope` cancels it too, so the one condition
     * covers both.
     */
    private suspend fun loop() {
        while (currentCoroutineContext().isActive) {
            val security = registrations.security(selection.id, Tier.HIGH)
            val started = Instant.now()
            var connectMs: Double? = null
            var result: SoakResult
            try {
                val peripheral = scanner.createPeripheral(selection.find())
                val secure = SecurePeripheral(peripheral, options.value, security)
                try {
                    val before = TimeSource.Monotonic.markNow()
                    peripheral.connect()
                    connectMs = before.elapsedNow().inWholeMicroseconds / 1000.0
                    recordConnect(connectMs)
                    result = try {
                        echo(secure)
                        SoakResult.PASSED
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        _state.update { it.copy(commandFailures = it.commandFailures + 1) }
                        SoakResult.COMMAND_FAILED
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    _state.update { it.copy(connectionFailures = it.connectionFailures + 1) }
                    result = SoakResult.CONNECTION_FAILED
                } finally {
                    secure.close()
                }
            } catch (e: CancellationException) {
                // Stop cancelled the cycle. It is not counted and it has no sample.
                break
            } catch (e: Exception) {
                _state.update { it.copy(connectionFailures = it.connectionFailures + 1) }
                result = SoakResult.CONNECTION_FAILED
            }
            _state.update { it.copy(tests = it.tests + 1, samples = it.samples + SoakSample(it.samples.size + 1, started, connectMs, result)) }
            tick()
            val delaySeconds = Random.nextInt(options.value.minCycleDelay.inWholeSeconds.toInt(), options.value.maxCycleDelay.inWholeSeconds.toInt() + 1)
            try {
                delay(delaySeconds.seconds)
            } catch (e: CancellationException) {
                break
            }
        }
        _state.update { it.copy(isRunning = false) }
    }

    /**
     * Sends MCUmgr's os echo through the cycle's session and compares the
     * reply with the text sent. The echo carries a CBOR text string, so the
     * text is printable ASCII, and its 1536 characters span several segments.
     * The transport's `held` is the cycle's session, so the transport opens
     * no session of its own.
     */
    private suspend fun echo(secure: SecurePeripheral) {
        val text = String(CharArray(1536) { Random.nextInt(0x20, 0x7F).toChar() })
        val transport = NoiseMcuMgrTransport(scope, { secure }) { throw IllegalStateException("The soak cycle's session is closed.") }
        val reply = try {
            // Nordic's calls block until the device has answered.
            withContext(Dispatchers.IO) { DefaultManager(transport).echo(text) }
        } finally {
            transport.release()
        }
        if (!reply.isSuccess || reply.r != text) {
            throw BleTransportException("The echoed text does not match the text sent.")
        }
    }

    private fun recordConnect(ms: Double) {
        connects = connects.add(ms)
        val averageMs = connects.averageMs
        _state.update {
            it.copy(
                minConnectMs = minOf(it.minConnectMs ?: ms, ms),
                maxConnectMs = maxOf(it.maxConnectMs ?: ms, ms),
                avgConnectMs = averageMs,
            )
        }
    }
}
