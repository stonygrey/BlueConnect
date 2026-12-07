// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import com.stonygrey.blueconnect.abstractions.BleScanner
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.abstractions.ConnectionState
import com.stonygrey.blueconnect.link.SecurePeripheral
import com.stonygrey.zaffre.data.RegistrationRepository
import com.stonygrey.zaffre.data.SelectedDevice
import com.stonygrey.zaffre.data.Tier
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** The open session: the id of its device and the tier of the registration it was opened with. */
data class OpenSession(val deviceId: String, val tier: Tier)

/**
 * The session the user opened with Connect on the device's page. The app has
 * at most one. While it is open, commands, MCUmgr, and a firmware update use
 * it. With no session open, each of them opens a connection for itself.
 *
 * The session is closed when the device disconnects, and when another device
 * or none is selected.
 */
class DeviceSession(
    private val scanner: BleScanner,
    private val options: StateFlow<BlueConnectOptions>,
    private val registrations: RegistrationRepository,
    private val selection: SelectedDevice,
    private val scope: CoroutineScope,
) {
    private val gate = Mutex()
    private val _state = MutableStateFlow<OpenSession?>(null)

    /** The open session; null when none is open. */
    val state: StateFlow<OpenSession?> = _state.asStateFlow()
    private val _lost = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    /** Emits when the session ends because the device disconnected, and not when [close] ends it. */
    val lost: SharedFlow<Unit> = _lost.asSharedFlow()
    private var peripheral: SecurePeripheral? = null
    private var watcher: Job? = null

    init {
        scope.launch {
            selection.state.map { it?.id }.distinctUntilChanged().drop(1).collect { close() }
        }
    }

    /** The open session when it is with the device [id]; null otherwise. */
    fun peripheral(id: String?): SecurePeripheral? = peripheral.takeIf { id != null && _state.value?.deviceId == id }

    /**
     * Connects to the selected device and runs the Noise handshake with the
     * app's registration in [tier], so that a registration the device does not have
     * fails here.
     */
    suspend fun open(tier: Tier) {
        close()
        val id = selection.id ?: throw IllegalStateException("No device is selected. Select one in the device list.")
        val secure = SecurePeripheral(scanner.createPeripheral(selection.find()), options.value, registrations.security(id, tier))
        try {
            secure.peripheral.connect()
            secure.establish()
        } catch (e: Exception) {
            secure.close()
            throw e
        }
        gate.withLock {
            peripheral = secure
            _state.value = OpenSession(id, tier)
            watcher = scope.launch {
                secure.peripheral.states.first { it == ConnectionState.DISCONNECTED }
                if (release(secure)) _lost.tryEmit(Unit)
            }
        }
    }

    suspend fun close() {
        peripheral?.let { release(it) }
    }

    /**
     * Closes [secure] when it is the open session. A session that was replaced
     * while the call was waiting is left alone. Returns true when it closed
     * the session.
     */
    private suspend fun release(secure: SecurePeripheral): Boolean {
        gate.withLock {
            if (peripheral !== secure) return false
            peripheral = null
            _state.value = null
            watcher = null
        }
        secure.close()
        return true
    }
}
