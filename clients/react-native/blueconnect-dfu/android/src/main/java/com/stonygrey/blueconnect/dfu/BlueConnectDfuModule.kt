// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.dfu

import expo.modules.kotlin.exception.CodedException
import expo.modules.kotlin.functions.Coroutine
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import kotlin.coroutines.resume
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import no.nordicsemi.android.mcumgr.dfu.FirmwareUpgradeCallback
import no.nordicsemi.android.mcumgr.dfu.FirmwareUpgradeController
import no.nordicsemi.android.mcumgr.dfu.mcuboot.FirmwareUpgradeManager
import no.nordicsemi.android.mcumgr.exception.McuMgrException
import no.nordicsemi.android.mcumgr.image.McuMgrImage
import no.nordicsemi.android.mcumgr.managers.ImageManager

/**
 * Runs Nordic's `FirmwareUpgradeManager` for the JavaScript side. The manager
 * uploads the image to the second slot, marks it for one trial start, resets
 * the device, and confirms the image once the device answers again.
 */
class BlueConnectDfuModule : Module() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var transport: JsTransport? = null
    private var controller: FirmwareUpgradeController? = null

    override fun definition() = ModuleDefinition {
        Name("BlueConnectDfu")

        Events("exchange", "connect", "release", "step", "progress")

        OnDestroy { scope.cancel() }

        Function("parseImage") { image: ByteArray ->
            try {
                val parsed = McuMgrImage.fromBytes(image)
                val v = parsed.header.version
                mapOf("version" to "${v.major.toUByte()}.${v.minor.toUByte()}.${v.revision.toUShort()}", "hash" to parsed.hash)
            } catch (e: McuMgrException) {
                throw CodedException("not-an-image", "The file is not a signed firmware image.", e)
            }
        }

        AsyncFunction("readRunning") Coroutine { ->
            // The image list command is a few bytes long, so any frame limit
            // a transport has is enough for it.
            val transport = open(256)
            try {
                val active = withContext(Dispatchers.IO) { ImageManager(transport).list().images?.firstOrNull { it.active } }
                mapOf("version" to active?.version, "hash" to (active?.hash ?: ByteArray(0)))
            } catch (e: McuMgrException) {
                throw CodedException("mcumgr", e.message ?: e.javaClass.simpleName, e)
            } finally {
                close(transport)
            }
        }

        AsyncFunction("update") Coroutine { image: ByteArray, maxFrameLength: Int ->
            val transport = open(maxFrameLength)
            try {
                withContext(Dispatchers.Main) { run(transport, image) }
            } finally {
                controller = null
                close(transport)
            }
        }

        Function("cancel") { controller?.cancel() }

        Function("disconnected") { transport?.disconnected() }

        Function("reply") { id: Int, frame: ByteArray?, error: String? -> transport?.reply(id, frame, error) }
    }

    /** Runs the library's update. Returns null when it completed, and otherwise the reason it stopped. */
    private suspend fun run(transport: JsTransport, image: ByteArray): String? =
        suspendCancellableCoroutine { continuation ->
            val manager = FirmwareUpgradeManager(transport)
            manager.setMode(FirmwareUpgradeManager.Mode.TEST_AND_CONFIRM)
            manager.setFirmwareUpgradeCallback(object : FirmwareUpgradeCallback<FirmwareUpgradeManager.State> {
                override fun onUpgradeStarted(controller: FirmwareUpgradeController) {
                    this@BlueConnectDfuModule.controller = controller
                }

                override fun onStateChanged(prevState: FirmwareUpgradeManager.State, newState: FirmwareUpgradeManager.State) {
                    val step = when (newState) {
                        FirmwareUpgradeManager.State.VALIDATE -> "checking"
                        FirmwareUpgradeManager.State.UPLOAD -> "uploading"
                        FirmwareUpgradeManager.State.TEST -> "testing"
                        FirmwareUpgradeManager.State.RESET -> "resetting"
                        FirmwareUpgradeManager.State.CONFIRM -> "confirming"
                        else -> return
                    }
                    sendEvent("step", mapOf("step" to step))
                }

                override fun onUploadProgressChanged(bytesSent: Int, imageSize: Int, timestamp: Long) {
                    sendEvent("progress", mapOf("bytesSent" to bytesSent, "imageLength" to imageSize))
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
                // JavaScript waits for the device to advertise again, so no
                // estimate of the slot exchange time is given.
                manager.start(image, FirmwareUpgradeManager.Settings.Builder().build())
            } catch (e: McuMgrException) {
                if (continuation.isActive) continuation.resume(e.message ?: e.javaClass.simpleName)
            }
        }

    private fun open(maxFrameLength: Int): JsTransport =
        JsTransport(scope, maxFrameLength) { name, body -> sendEvent(name, body) }.also { transport = it }

    private fun close(transport: JsTransport) {
        transport.release()
        if (this.transport === transport) this.transport = null
    }
}
