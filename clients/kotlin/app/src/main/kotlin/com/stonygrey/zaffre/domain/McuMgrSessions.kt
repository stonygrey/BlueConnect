// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import com.stonygrey.blueconnect.abstractions.BleScanner
import com.stonygrey.blueconnect.abstractions.BleTransportException
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.abstractions.ThroughputControl
import com.stonygrey.blueconnect.link.SecurePeripheral
import com.stonygrey.zaffre.data.RegistrationRepository
import com.stonygrey.zaffre.data.SelectedDevice
import com.stonygrey.zaffre.data.Tier
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow

/**
 * Makes the transports that carry MCUmgr frames to the selected device. Every
 * frame goes through a high privilege Noise session, because the device runs
 * MCUmgr commands for no other session. A transport uses the session the user
 * opened on the device's page while that session is open.
 */
class McuMgrSessions(
    private val scanner: BleScanner,
    private val options: StateFlow<BlueConnectOptions>,
    private val registrations: RegistrationRepository,
    private val selection: SelectedDevice,
    private val deviceSession: DeviceSession,
    private val scope: CoroutineScope,
) {
    /**
     * A transport that opens its session when the first frame is sent. A
     * device that is not found is looked for again until [reappear] has
     * passed. A firmware update gives the time a device takes to exchange its
     * image slots and advertise again. A single command gives none.
     */
    fun transport(reappear: Duration = Duration.ZERO) = NoiseMcuMgrTransport(scope, ::held) { open(reappear) }

    /**
     * The session the user opened with the selected device; null when there is
     * none. A low privilege session is an error, because the device accepts
     * one connection, so the transport cannot open its own.
     */
    private fun held(): SecurePeripheral? {
        val open = deviceSession.peripheral(selection.id) ?: return null
        check(deviceSession.state.value?.tier == Tier.HIGH) { "The open session is low privilege. Disconnect, and MCUmgr opens a high privilege session." }
        return open
    }

    private suspend fun open(reappear: Duration): SecurePeripheral {
        val id = selection.id
        if (registrations.registration(id, Tier.HIGH) == null) throw IllegalStateException("MCUmgr needs a high privilege registration with the device.")
        val started = TimeSource.Monotonic.markNow()
        while (true) {
            var secure: SecurePeripheral? = null
            try {
                val peripheral = scanner.createPeripheral(selection.find())
                secure = SecurePeripheral(peripheral, options.value, registrations.security(id, Tier.HIGH))
                peripheral.connect()
                (peripheral as? ThroughputControl)?.requestHighThroughput()
                return secure
            } catch (e: CancellationException) {
                secure?.close()
                throw e
            } catch (e: BleTransportException) {
                secure?.close()
                if (started.elapsedNow() > reappear) throw e
                delay(1.seconds)
            }
        }
    }
}
