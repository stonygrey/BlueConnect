// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre

import android.app.Application
import android.content.Context
import android.util.Log
import com.stonygrey.blueconnect.abstractions.BleScanner
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.android.AndroidScanner
import com.stonygrey.blueconnect.core.IoLog
import com.stonygrey.zaffre.data.SelectedDevice
import com.stonygrey.zaffre.data.EncryptedCredentialStore
import com.stonygrey.zaffre.data.RegistrationRepository
import com.stonygrey.zaffre.data.PreferencesLinkLogSettings
import com.stonygrey.zaffre.domain.CommandRunner
import com.stonygrey.zaffre.domain.DeviceSession
import com.stonygrey.zaffre.domain.FirmwareUpdater
import com.stonygrey.zaffre.domain.LinkCapture
import com.stonygrey.zaffre.domain.McuMgrRunner
import com.stonygrey.zaffre.domain.McuMgrSessions
import com.stonygrey.zaffre.domain.SoakLoop
import com.stonygrey.zaffre.domain.Toasts
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

/**
 * The Kotlin client of the BlueConnect device. The object graph is built by hand
 * in [AppContainer].
 */
class ZaffreApplication : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        IoLog.sink = object : IoLog.Sink {
            override fun info(tag: String, line: String) {
                Log.i(tag, line)
            }

            override fun warn(tag: String, line: String) {
                Log.w(tag, line)
            }

            override fun debug(tag: String, line: String) {
                Log.d(tag, line)
            }
        }
        container = AppContainer(this)
    }
}

class AppContainer(context: Context) {
    /**
     * The options each session is created with. [linkCapture] sets
     * `logPlaintext` in the value, and the next session is created with it.
     */
    val options = MutableStateFlow(BlueConnectOptions())
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    // Made before the objects that create sessions, so that the first
    // session has the log's setting of `logPlaintext`.
    val linkCapture = LinkCapture(IoLog.lines, options, PreferencesLinkLogSettings(context), scope)
    val scanner: BleScanner = AndroidScanner(context, options.value, scope)
    val registrations = RegistrationRepository(EncryptedCredentialStore(context), scanner, context.filesDir)
    val selection = SelectedDevice(scanner, registrations, scope)
    val toasts = Toasts()
    val deviceSession = DeviceSession(scanner, options, registrations, selection, scope)
    val commands = CommandRunner(scanner, options, registrations, selection, deviceSession, toasts)
    val loop = SoakLoop(scanner, options, registrations, selection, deviceSession, toasts, scope)
    val sessions = McuMgrSessions(scanner, options, registrations, selection, deviceSession, scope)
    val updater = FirmwareUpdater(sessions, commands, toasts)
    val mcuMgr = McuMgrRunner(sessions, commands, toasts)

    init {
        // A session that ends because the device disconnected is reported, as
        // a failed command is. The device restarts during a firmware update,
        // and the update card reports that, so no toast is shown then.
        scope.launch {
            deviceSession.lost.collect {
                if (!updater.state.value.isRunning) toasts.error("The connection to the device was lost.")
            }
        }
    }
}

val Context.container: AppContainer
    get() = (applicationContext as ZaffreApplication).container
