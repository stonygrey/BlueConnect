// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect_dfu

import io.flutter.embedding.engine.plugins.FlutterPlugin
import kotlin.coroutines.resume
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import no.nordicsemi.android.mcumgr.dfu.FirmwareUpgradeCallback
import no.nordicsemi.android.mcumgr.dfu.FirmwareUpgradeController
import no.nordicsemi.android.mcumgr.dfu.mcuboot.FirmwareUpgradeManager
import no.nordicsemi.android.mcumgr.exception.McuMgrException
import no.nordicsemi.android.mcumgr.image.McuMgrImage
import no.nordicsemi.android.mcumgr.managers.ImageManager

/**
 * Runs Nordic's `FirmwareUpgradeManager` for the Dart side. The manager
 * uploads the image to the second slot, marks it for one trial start, resets
 * the device, and confirms the image once the device answers again.
 */
class BlueconnectDfuPlugin : FlutterPlugin, DfuHostApi {
    private var scope: CoroutineScope? = null
    private var dart: DfuFlutterApi? = null
    private var transport: DartTransport? = null
    private var controller: FirmwareUpgradeController? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
        dart = DfuFlutterApi(binding.binaryMessenger)
        DfuHostApi.setUp(binding.binaryMessenger, this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        DfuHostApi.setUp(binding.binaryMessenger, null)
        scope?.cancel()
        scope = null
        dart = null
    }

    override fun parseImage(image: ByteArray): ImageMessage {
        try {
            val parsed = McuMgrImage.fromBytes(image)
            val v = parsed.header.version
            return ImageMessage("${v.major.toUByte()}.${v.minor.toUByte()}.${v.revision.toUShort()}", parsed.hash)
        } catch (e: McuMgrException) {
            throw FlutterError("not-an-image", "The file is not a signed firmware image.")
        }
    }

    override suspend fun readRunning(): RunningImageMessage {
        val transport = open(MAX_LIST_FRAME)
        try {
            val active = withContext(Dispatchers.IO) { ImageManager(transport).list().images?.firstOrNull { it.active } }
            return RunningImageMessage(active?.version, active?.hash ?: ByteArray(0))
        } catch (e: McuMgrException) {
            throw FlutterError("mcumgr", e.message ?: e.javaClass.simpleName)
        } finally {
            close(transport)
        }
    }

    override suspend fun update(image: ByteArray, maxFrameLength: Long): String? {
        val transport = open(maxFrameLength.toInt())
        try {
            return run(transport, image)
        } finally {
            controller = null
            close(transport)
        }
    }

    /** Runs the library's update. Returns null when it completed, and otherwise the reason it stopped. */
    private suspend fun run(transport: DartTransport, image: ByteArray): String? =
        suspendCancellableCoroutine { continuation ->
            val manager = FirmwareUpgradeManager(transport)
            manager.setMode(FirmwareUpgradeManager.Mode.TEST_AND_CONFIRM)
            manager.setFirmwareUpgradeCallback(object : FirmwareUpgradeCallback<FirmwareUpgradeManager.State> {
                override fun onUpgradeStarted(controller: FirmwareUpgradeController) {
                    this@BlueconnectDfuPlugin.controller = controller
                }

                override fun onStateChanged(prevState: FirmwareUpgradeManager.State, newState: FirmwareUpgradeManager.State) {
                    val step = when (newState) {
                        FirmwareUpgradeManager.State.VALIDATE -> UpdateStepMessage.CHECKING
                        FirmwareUpgradeManager.State.UPLOAD -> UpdateStepMessage.UPLOADING
                        FirmwareUpgradeManager.State.TEST -> UpdateStepMessage.TESTING
                        FirmwareUpgradeManager.State.RESET -> UpdateStepMessage.RESETTING
                        FirmwareUpgradeManager.State.CONFIRM -> UpdateStepMessage.CONFIRMING
                        else -> return
                    }
                    scope?.launch { dart?.stepChanged(step) }
                }

                override fun onUploadProgressChanged(bytesSent: Int, imageSize: Int, timestamp: Long) {
                    scope?.launch { dart?.uploadProgress(bytesSent.toLong(), imageSize.toLong()) }
                }

                override fun onUpgradeCompleted() {
                    if (continuation.isActive) continuation.resume(null)
                }

                override fun onUpgradeFailed(state: FirmwareUpgradeManager.State, error: McuMgrException) {
                    if (continuation.isActive) continuation.resume(error.message ?: error.javaClass.simpleName)
                }

                override fun onUpgradeCanceled(state: FirmwareUpgradeManager.State) {
                    if (continuation.isActive) continuation.resume("Canceled")
                }
            })
            continuation.invokeOnCancellation { manager.cancel() }
            try {
                // Dart waits for the device to advertise again, so no estimate
                // of the slot exchange time is given.
                manager.start(image, FirmwareUpgradeManager.Settings.Builder().build())
            } catch (e: McuMgrException) {
                if (continuation.isActive) continuation.resume(e.message ?: e.javaClass.simpleName)
            }
        }

    override fun cancel() {
        controller?.cancel()
    }

    override fun disconnected() {
        transport?.disconnected()
    }

    private fun open(maxFrameLength: Int): DartTransport {
        val scope = this.scope ?: throw FlutterError("detached", "The plugin is not attached to a Flutter engine.")
        val dart = this.dart ?: throw FlutterError("detached", "The plugin is not attached to a Flutter engine.")
        return DartTransport(scope, dart, maxFrameLength).also { transport = it }
    }

    private fun close(transport: DartTransport) {
        if (this.transport === transport) this.transport = null
        transport.release()
    }

    private companion object {
        /** The image list command is a few bytes long, so any frame limit a transport has is enough for it. */
        const val MAX_LIST_FRAME = 256
    }
}
