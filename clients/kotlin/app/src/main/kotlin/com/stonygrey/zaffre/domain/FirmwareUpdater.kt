// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import android.util.Log
import com.stonygrey.blueconnect.abstractions.BleScanner
import com.stonygrey.blueconnect.abstractions.BleTransportException
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.abstractions.ThroughputControl
import com.stonygrey.blueconnect.verdigris.VerdigrisPeripheral
import com.stonygrey.zaffre.data.PairingRepository
import com.stonygrey.zaffre.data.SelectedDevice
import com.stonygrey.zaffre.data.Tier
import kotlin.coroutines.cancellation.CancellationException
import kotlin.coroutines.resume
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import no.nordicsemi.android.mcumgr.dfu.FirmwareUpgradeCallback
import no.nordicsemi.android.mcumgr.dfu.FirmwareUpgradeController
import no.nordicsemi.android.mcumgr.dfu.mcuboot.FirmwareUpgradeManager
import no.nordicsemi.android.mcumgr.exception.McuMgrException
import no.nordicsemi.android.mcumgr.image.McuMgrImage
import no.nordicsemi.android.mcumgr.managers.ImageManager
import no.nordicsemi.android.mcumgr.response.img.McuMgrImageStateResponse

/** A firmware image the user chose: the file's name, its bytes, and the version in its MCUboot header. */
class FirmwareImage(val name: String, val bytes: ByteArray, val version: String)

data class UpdateState(
    /** The version the device reported, or null before it has been read. */
    val deviceVersion: String? = null,
    val image: FirmwareImage? = null,
    val isRunning: Boolean = false,
    /** Upload progress from 0 to 1, or null outside the upload. */
    val progress: Float? = null,
    /** The line under the progress bar: the step, the result, or the failure. */
    val status: String = "",
)

/**
 * Updates the selected device's firmware. Nordic's `FirmwareUpgradeManager`
 * runs the sequence: it uploads the image to the second slot, marks it for one
 * trial start, resets the device, and confirms the image once the device
 * answers again. Its frames go through [NoiseMcuMgrTransport], so each one is a
 * command on a high privilege Noise session.
 *
 * The confirm is sent on a session opened with the new firmware. If the new
 * firmware cannot open that session, no confirm is sent, and the device goes
 * back to the previous image.
 */
class FirmwareUpdater(
    private val scanner: BleScanner,
    private val options: BlueConnectOptions,
    private val pairings: PairingRepository,
    private val selection: SelectedDevice,
    private val commands: CommandRunner,
    private val scope: CoroutineScope,
) {
    private val _state = MutableStateFlow(UpdateState())
    val state: StateFlow<UpdateState> = _state.asStateFlow()

    private var controller: FirmwareUpgradeController? = null

    /** Reads the MCUboot header of a chosen file. A file that is not a signed image is refused. */
    fun choose(name: String, bytes: ByteArray) {
        try {
            val v = McuMgrImage.fromBytes(bytes).header.version
            val version = "${v.major.toUByte()}.${v.minor.toUByte()}.${v.revision.toUShort()}"
            _state.update { it.copy(image = FirmwareImage(name, bytes, version), status = "") }
        } catch (e: McuMgrException) {
            _state.update { it.copy(image = null, status = "$name is not a signed firmware image.") }
        }
    }

    /** Reads the version of the image the device is running. */
    suspend fun readVersion() {
        commands.exclusive {
            val transport = transport()
            try {
                val active = running(transport)
                _state.update { it.copy(deviceVersion = active?.version) }
            } finally {
                transport.release()
            }
        }
    }

    /** The slot of the image the device is running. */
    private suspend fun running(transport: NoiseMcuMgrTransport): McuMgrImageStateResponse.ImageSlot? =
        withContext(Dispatchers.IO) { ImageManager(transport).list().images?.firstOrNull { it.active } }

    suspend fun start() {
        val image = _state.value.image ?: return
        commands.exclusive {
            val transport = transport()
            try {
                _state.update { it.copy(isRunning = true, progress = null, status = "Starting") }
                val failure = run(transport, image)
                if (failure != null) {
                    _state.update { it.copy(status = failure) }
                    return@exclusive
                }
                // The library reports completion when MCUboot has refused the
                // image and started the previous one, so the running image is
                // compared with the one sent.
                _state.update { it.copy(progress = null, status = "Checking the running image") }
                val active = running(transport)
                val installed = active?.hash?.contentEquals(McuMgrImage.getHash(image.bytes)) == true
                _state.update {
                    it.copy(
                        deviceVersion = active?.version,
                        status = if (installed) {
                            "Updated to ${image.version}"
                        } else {
                            "Failed: the device did not install the image. It is running ${active?.version ?: "an unknown version"}."
                        },
                    )
                }
            } finally {
                controller = null
                _state.update { it.copy(isRunning = false, progress = null) }
                transport.release()
            }
        }
    }

    fun cancel() {
        controller?.cancel()
    }

    /** Runs the library's update. Returns null when it completed, and otherwise the line to show. */
    private suspend fun run(transport: NoiseMcuMgrTransport, image: FirmwareImage): String? =
        suspendCancellableCoroutine { continuation ->
            val manager = FirmwareUpgradeManager(transport)
            manager.setMode(FirmwareUpgradeManager.Mode.TEST_AND_CONFIRM)
            manager.setFirmwareUpgradeCallback(object : FirmwareUpgradeCallback<FirmwareUpgradeManager.State> {
                override fun onUpgradeStarted(controller: FirmwareUpgradeController) {
                    this@FirmwareUpdater.controller = controller
                }

                override fun onStateChanged(prevState: FirmwareUpgradeManager.State, newState: FirmwareUpgradeManager.State) {
                    val status = when (newState) {
                        FirmwareUpgradeManager.State.VALIDATE -> "Checking the device"
                        FirmwareUpgradeManager.State.UPLOAD -> "Uploading"
                        FirmwareUpgradeManager.State.TEST -> "Marking the image for a trial start"
                        FirmwareUpgradeManager.State.RESET -> "Restarting"
                        FirmwareUpgradeManager.State.CONFIRM -> "Confirming"
                        else -> return
                    }
                    _state.update { it.copy(status = status, progress = if (newState == FirmwareUpgradeManager.State.UPLOAD) 0f else null) }
                }

                override fun onUploadProgressChanged(bytesSent: Int, imageSize: Int, timestamp: Long) {
                    val fraction = bytesSent.toFloat() / imageSize
                    _state.update { it.copy(progress = fraction, status = "Uploading ${(fraction * 100).toInt()}%") }
                }

                override fun onUpgradeCompleted() {
                    if (continuation.isActive) continuation.resume(null)
                }

                override fun onUpgradeFailed(state: FirmwareUpgradeManager.State, error: McuMgrException) {
                    Log.w(CommandRunner.TAG, "Firmware update failed in $state.", error)
                    if (continuation.isActive) continuation.resume("Failed: ${describe(error)}")
                }

                override fun onUpgradeCanceled(state: FirmwareUpgradeManager.State) {
                    if (continuation.isActive) continuation.resume("Canceled")
                }
            })
            continuation.invokeOnCancellation { manager.cancel() }
            try {
                // The transport waits for the device to advertise again, so no
                // estimate of the slot exchange time is given.
                manager.start(image.bytes, FirmwareUpgradeManager.Settings.Builder().build())
            } catch (e: McuMgrException) {
                if (continuation.isActive) continuation.resume("Failed: ${describe(e)}")
            }
        }

    private fun transport() = NoiseMcuMgrTransport(scope, ::open)

    /**
     * Opens a high privilege session with the selected device. After a reset
     * the device takes time to exchange its image slots and start advertising,
     * so a device that is not found is looked for again until [REAPPEAR] has
     * passed.
     */
    private suspend fun open(): VerdigrisPeripheral {
        val id = selection.id
        if (pairings.pairing(id, Tier.HIGH) == null) throw IllegalStateException("A firmware update needs a high privilege pairing.")
        val started = TimeSource.Monotonic.markNow()
        while (true) {
            var verdigris: VerdigrisPeripheral? = null
            try {
                val peripheral = scanner.createPeripheral(selection.find())
                verdigris = VerdigrisPeripheral(peripheral, options, pairings.security(id, Tier.HIGH))
                peripheral.connect()
                (peripheral as? ThroughputControl)?.requestHighThroughput()
                return verdigris
            } catch (e: CancellationException) {
                verdigris?.close()
                throw e
            } catch (e: BleTransportException) {
                verdigris?.close()
                if (started.elapsedNow() > REAPPEAR) throw e
                delay(1.seconds)
            }
        }
    }

    private companion object {
        val REAPPEAR = 90.seconds
    }
}
