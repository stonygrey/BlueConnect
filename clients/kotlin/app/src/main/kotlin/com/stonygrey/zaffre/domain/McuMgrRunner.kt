// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import android.util.Log
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import no.nordicsemi.android.mcumgr.exception.McuMgrErrorException

/**
 * Runs one MCUmgr command against the selected device. Each command opens its
 * own high privilege session and closes it when the device has answered. The
 * command gate of [CommandRunner] is held meanwhile, so nothing else is sent to
 * the device.
 */
class McuMgrRunner(
    private val sessions: McuMgrSessions,
    private val commands: CommandRunner,
    private val toasts: Toasts,
) {
    /**
     * The command's report, or the sentence to show when it failed. Returns
     * null when another command holds the gate.
     */
    suspend fun run(command: McuMgrCommand, arguments: Map<String, String>): Result<Report>? =
        send { transport -> command.run(transport, arguments) }?.also { result ->
            // The page keeps the failure as its status. It is also shown as a
            // toast, as every failure of the device is.
            result.exceptionOrNull()?.message?.let(toasts::error)
        }

    /**
     * The numbers of the groups the device serves. The value is null when the
     * device has no enumeration group. Returns null when another command
     * holds the gate.
     */
    suspend fun servedGroups(): Result<List<Int>?>? = send { transport -> McuMgrCommands.servedGroups(transport) }

    private suspend fun <T> send(body: (NoiseMcuMgrTransport) -> T): Result<T>? {
        var result: Result<T>? = null
        commands.exclusive {
            val transport = sessions.transport()
            result = try {
                // Nordic's calls block until the device has answered.
                Result.success(withContext(Dispatchers.IO) { body(transport) })
            } catch (e: CancellationException) {
                throw e
            } catch (e: McuMgrErrorException) {
                Result.failure(IllegalStateException(McuMgrCommands.describe(e)))
            } catch (e: Exception) {
                Log.w(CommandRunner.TAG, "MCUmgr command failed.", e)
                Result.failure(IllegalStateException(describe(e)))
            } finally {
                transport.release()
            }
        }
        return result
    }
}
