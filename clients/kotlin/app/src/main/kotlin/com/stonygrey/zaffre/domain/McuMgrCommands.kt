// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import java.util.Date
import java.util.TimeZone
import no.nordicsemi.android.mcumgr.McuManager
import no.nordicsemi.android.mcumgr.McuMgrErrorCode
import no.nordicsemi.android.mcumgr.McuMgrTransport
import no.nordicsemi.android.mcumgr.exception.McuMgrErrorException
import no.nordicsemi.android.mcumgr.managers.DefaultManager
import no.nordicsemi.android.mcumgr.managers.ImageManager
import no.nordicsemi.android.mcumgr.response.McuMgrResponse
import no.nordicsemi.android.mcumgr.response.img.McuMgrImageStateResponse
import no.nordicsemi.android.mcumgr.util.CBOR

enum class ParameterKind {
    /** Text, passed as it is typed. */
    TEXT,

    /** Bytes, typed in hexadecimal. */
    HEX,
}

/** One value a command takes. The command page shows a field for it. */
class Parameter(val name: String, val description: String, val kind: ParameterKind = ParameterKind.TEXT, val optional: Boolean = false)

/** What a command returned: a line of text or a table. */
class Report(val text: String? = null, val columns: List<String>? = null, val rows: List<List<String>>? = null)

/**
 * One MCUmgr command a user can run against the device. [run] sends the
 * command through Nordic's library and blocks until the device has answered,
 * so it is called off the main thread. [groupId] is the MCUmgr group number,
 * which is compared with the groups the device lists.
 */
class McuMgrCommand(
    val groupId: Int,
    val group: String,
    val name: String,
    val description: String,
    val parameters: List<Parameter> = emptyList(),
    val run: (McuMgrTransport, Map<String, String>) -> Report,
)

/**
 * The MCUmgr commands the app can run: the OS and image groups, and the list
 * of groups from the enumeration group. The firmware serves no other group.
 */
object McuMgrCommands {
    const val GROUP_OS = 0
    const val GROUP_IMAGE = 1
    const val GROUP_ENUMERATION = 10

    private val hash = Parameter("hash", "The image's hash, as the image list prints it.", ParameterKind.HEX)

    val all: List<McuMgrCommand> = listOf(
        McuMgrCommand(GROUP_OS, "os", "echo", "Sends text and shows what the device returns.", listOf(Parameter("text", "The text to send."))) { t, a ->
            Report(DefaultManager(t).echo(a.getValue("text")).checked().r)
        },
        McuMgrCommand(GROUP_OS, "os", "info", "Shows the kernel, the board, the bootloader, and the MCUmgr buffers.") { t, _ -> information(t) },
        McuMgrCommand(GROUP_OS, "os", "tasks", "Lists the device's threads.") { t, _ ->
            Report(
                columns = listOf("Thread", "Priority", "State", "Stack used", "Stack size"),
                rows = DefaultManager(t).taskstats().checked().tasks.orEmpty().map { (name, s) -> row(name, s.prio, s.state, s.stkuse, s.stksiz) },
            )
        },
        McuMgrCommand(GROUP_OS, "os", "memory", "Lists the device's heaps.") { t, _ ->
            // Zephyr returns the heaps in a map named "tasks", where the
            // library looks for "mpools", so the reply's own values are read.
            // Each heap is named by its index. The block size is 1 byte, and
            // Zephyr leaves it out unless it was built to send it.
            val pools = CBOR.toObjectMap(DefaultManager(t).mpstat().checked().payload)["tasks"] as? Map<*, *>
            Report(
                columns = listOf("Heap", "Bytes", "Free", "Least free"),
                rows = pools.orEmpty().mapNotNull { (name, value) ->
                    val pool = value as? Map<*, *> ?: return@mapNotNull null
                    val size = (pool["blksiz"] as? Number)?.toLong() ?: 1
                    row(name, *listOf("nblks", "nfree", "min").map { key -> (pool[key] as? Number)?.let { it.toLong() * size } }.toTypedArray())
                },
            )
        },
        McuMgrCommand(GROUP_OS, "os", "time", "Shows the device's date and time.") { t, _ ->
            Report(DefaultManager(t).readDatetime().checked().datetime)
        },
        McuMgrCommand(GROUP_OS, "os", "set-time", "Sets the device's date and time to this phone's.") { t, _ ->
            DefaultManager(t).writeDatetime(Date(), TimeZone.getDefault()).checked()
            Report("The time is set.")
        },
        McuMgrCommand(GROUP_OS, "os", "reset", "Resets the device.") { t, _ ->
            DefaultManager(t).reset().checked()
            Report("The device acknowledged the reset.")
        },

        McuMgrCommand(GROUP_IMAGE, "image", "list", "Lists the images in the device's slots.") { t, _ -> slots(ImageManager(t).list()) },
        McuMgrCommand(GROUP_IMAGE, "image", "test", "Marks an image to be started once, on trial, at the next reset.", listOf(hash)) { t, a ->
            slots(ImageManager(t).test(bytes(a.getValue("hash"))))
        },
        McuMgrCommand(
            GROUP_IMAGE, "image", "confirm", "Confirms an image, so that MCUboot keeps it. With no hash, the running image is confirmed.",
            listOf(Parameter(hash.name, hash.description, hash.kind, optional = true)),
        ) { t, a -> slots(ImageManager(t).confirm(a["hash"]?.let(::bytes))) },
        McuMgrCommand(GROUP_IMAGE, "image", "erase", "Erases the slot an upload goes to.") { t, _ ->
            ImageManager(t).erase().checked()
            Report("The slot is erased.")
        },
        McuMgrCommand(GROUP_IMAGE, "image", "slots", "Shows the size of each slot.") { t, _ ->
            Report(
                columns = listOf("Image", "Slot", "Bytes"),
                rows = ImageManager(t).slots().checked().images.orEmpty().flatMap { image -> image.slots.orEmpty().map { row(image.image, it.slot, it.size) } },
            )
        },

        McuMgrCommand(GROUP_ENUMERATION, "device", "groups", "Lists the command groups the device has.") { t, _ ->
            Report(columns = listOf("Group", "Name"), rows = groups(t).map { row(it, groupName(it)) })
        },
    )

    /**
     * The numbers of the groups the device serves, or null when the device
     * has no enumeration group to ask.
     */
    fun servedGroups(transport: McuMgrTransport): List<Int>? =
        try {
            groups(transport)
        } catch (e: McuMgrErrorException) {
            if (e.groupCode == null && e.code == McuMgrErrorCode.NOT_SUPPORTED) null else throw e
        }

    /**
     * The sentence shown for an error the device returned. MCUmgr's general
     * codes are the values of `enum mcumgr_err_t` in Zephyr's
     * `mgmt/mcumgr/mgmt/mgmt_defines.h`.
     */
    fun describe(error: McuMgrErrorException): String {
        error.groupCode?.let { return "The device's ${groupName(it.group)} group returned its error ${it.rc}." }
        return when (error.code) {
            McuMgrErrorCode.UNKNOWN -> "The device reported an error and gave no reason."
            McuMgrErrorCode.NO_MEMORY -> "The device does not have the memory to run this command."
            McuMgrErrorCode.IN_VALUE -> "The device refused a value that was sent to it."
            McuMgrErrorCode.TIMEOUT -> "The device gave up waiting while it ran this command."
            McuMgrErrorCode.NO_ENTRY -> "The device has nothing with that name."
            McuMgrErrorCode.BAD_STATE -> "The device is not in a state to run this command."
            McuMgrErrorCode.TOO_LARGE -> "The reply does not fit in the device's MCUmgr buffer."
            McuMgrErrorCode.NOT_SUPPORTED -> "The device's firmware does not serve this command."
            McuMgrErrorCode.CORRUPT -> "The device received a request that was damaged."
            McuMgrErrorCode.BUSY -> "The device is busy with another request."
            McuMgrErrorCode.ACCESS_DENIED -> "The device refused access."
            McuMgrErrorCode.PROTOCOL_VERSION_TOO_OLD -> "The device's MCUmgr protocol is older than this app's."
            McuMgrErrorCode.PROTOCOL_VERSION_TOO_NEW -> "The device's MCUmgr protocol is newer than this app's."
            else -> error.message ?: "The device returned an error."
        }
    }

    private fun information(transport: McuMgrTransport): Report {
        val manager = DefaultManager(transport)
        val rows = mutableListOf(row("System", manager.appInfo("a").checked().output))
        // A device may have been built without either of these commands.
        try {
            val name = manager.bootloaderInfo(DefaultManager.BOOTLOADER_INFO_QUERY_BOOTLOADER).checked().bootloader
            val mode = manager.bootloaderInfo(DefaultManager.BOOTLOADER_INFO_MCUBOOT_QUERY_MODE).checked()
            rows += row("Bootloader", "$name, mode ${mode.mode}, downgrade prevention ${if (mode.noDowngrade) "on" else "off"}")
        } catch (_: McuMgrErrorException) {
        }
        try {
            val parameters = manager.params().checked()
            rows += row("MCUmgr buffers", "${parameters.bufCount} of ${parameters.bufSize} bytes")
        } catch (_: McuMgrErrorException) {
        }
        return Report(columns = listOf("Item", "Value"), rows = rows)
    }

    private fun slots(response: McuMgrImageStateResponse): Report = Report(
        columns = listOf("Image", "Slot", "Version", "State", "Hash"),
        rows = response.checked().images.orEmpty().map { s ->
            val state = listOfNotNull(
                "running".takeIf { s.active },
                "confirmed".takeIf { s.confirmed },
                "pending".takeIf { s.pending },
                "permanent".takeIf { s.permanent },
            ).joinToString(", ")
            row(s.image, s.slot, s.version, state, s.hash.joinToString("") { "%02x".format(it) })
        },
    )

    private fun groups(transport: McuMgrTransport): List<Int> = EnumerationManager(transport).list()

    private fun groupName(id: Int): String = when (id) {
        0 -> "os"
        1 -> "image"
        2 -> "stat"
        3 -> "settings"
        8 -> "fs"
        9 -> "shell"
        GROUP_ENUMERATION -> "enumeration"
        63 -> "zephyr"
        else -> "group $id"
    }

    private fun row(vararg cells: Any?): List<String> = cells.map { it?.toString() ?: "" }

    private fun bytes(hex: String): ByteArray {
        val digits = hex.replace(" ", "")
        require(digits.length % 2 == 0 && digits.all { it.isDigit() || it.lowercaseChar() in 'a'..'f' }) { "The hash is not hexadecimal." }
        return ByteArray(digits.length / 2) { digits.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    }

    /** Nordic's managers return a reply that carries an error. This throws it. */
    private fun <T : McuMgrResponse> T.checked(): T {
        if (!isSuccess) throw McuMgrErrorException(this)
        return this
    }

    /**
     * MCUmgr's enumeration group, which Nordic's library has no manager for.
     * The list command returns the number of every group the device serves.
     */
    private class EnumerationManager(transport: McuMgrTransport) : McuManager(GROUP_ENUMERATION, transport) {
        fun list(): List<Int> {
            val response = send(OP_READ, ID_LIST, null, SHORT_TIMEOUT, McuMgrResponse::class.java).checked()
            val groups = CBOR.toObjectMap(response.payload)["groups"] as? List<*> ?: return emptyList()
            return groups.mapNotNull { (it as? Number)?.toInt() }
        }

        private companion object {
            const val ID_LIST = 1
        }
    }
}
