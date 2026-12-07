// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.zaffre.AppContainer
import com.stonygrey.zaffre.data.Tier
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import com.stonygrey.zaffre.data.Selection
import com.stonygrey.zaffre.domain.AdvertisementBreakout
import com.stonygrey.zaffre.domain.LinkCapture
import com.stonygrey.zaffre.domain.LinkCaptureState
import com.stonygrey.zaffre.domain.LoopState
import com.stonygrey.zaffre.domain.OpenSession
import com.stonygrey.zaffre.domain.RssiColours
import com.stonygrey.zaffre.domain.RssiHistory
import com.stonygrey.zaffre.domain.SoakChart
import com.stonygrey.zaffre.domain.SoakSample
import com.stonygrey.zaffre.domain.SoakView
import com.stonygrey.zaffre.domain.getAdvertisingInterval
import com.stonygrey.zaffre.domain.getTemperature
import com.stonygrey.zaffre.domain.setAdvertisingInterval
import com.stonygrey.zaffre.domain.McuMgrCommand
import com.stonygrey.zaffre.domain.McuMgrCommands
import com.stonygrey.zaffre.domain.Report
import com.stonygrey.zaffre.domain.UpdateState
import com.stonygrey.zaffre.domain.describe
import java.io.File
import java.io.IOException
import java.time.Instant
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The UI state holders, one per screen, over the shared objects in [AppContainer]. */
class ZaffreViewModelFactory(private val container: AppContainer) : ViewModelProvider.Factory {
    @Suppress("UNCHECKED_CAST")
    override fun <T : ViewModel> create(modelClass: Class<T>): T =
        when (modelClass) {
            ScanViewModel::class.java -> ScanViewModel(container)
            NoiseViewModel::class.java -> NoiseViewModel(container)
            LoopViewModel::class.java -> LoopViewModel(container)
            UpdateViewModel::class.java -> UpdateViewModel(container)
            LinkLogViewModel::class.java -> LinkLogViewModel(container)
            McuMgrViewModel::class.java -> McuMgrViewModel(container)
            else -> throw IllegalArgumentException("Unknown ViewModel ${modelClass.name}")
        } as T
}

/**
 * A page of the app. The device list is the first page, a device's page lists
 * its sections, and each section is a page.
 */
sealed interface Screen {
    val title: String

    data object Devices : Screen {
        override val title = "Devices"
    }

    data object Device : Screen {
        override val title = "Device"
    }

    data object Security : Screen {
        override val title = "Security"
    }

    data object Commands : Screen {
        override val title = "Commands"
    }

    data object Firmware : Screen {
        override val title = "Firmware"
    }

    data object McuMgr : Screen {
        override val title = "MCUmgr"
    }

    /** One MCUmgr command, by its group and name. */
    data class McuMgrCommand(val group: String, val name: String) : Screen {
        override val title = "$group $name"
    }

    data object Soak : Screen {
        override val title = "Soak test"
    }

    /** A listed device's advertisement, decoded. */
    data object Advertisement : Screen {
        override val title = "Advertisement"
    }

    /** A listed device's advertisement as bytes. */
    data object AdvertisementRaw : Screen {
        override val title = "Advertisement"
    }
}

/**
 * The device list, its signal strength graph, and the pages that are open.
 * The device list is sampled from the scanner every 500 ms. Devices that
 * advertise a serial number come first, by name, and the rest follow by id.
 */
class ScanViewModel(private val container: AppContainer) : ViewModel() {
    private val _devices = MutableStateFlow<List<Advertisement>>(emptyList())
    val devices: StateFlow<List<Advertisement>> = _devices.asStateFlow()
    private val _scanFailure = MutableStateFlow<String?>(null)
    val scanFailure: StateFlow<String?> = _scanFailure.asStateFlow()
    val selected: StateFlow<Selection?> = container.selection.state

    /** The RSSI of each listed device over the last minute, which the signal strength graph draws. */
    private val _rssi = MutableStateFlow(RssiHistory.EMPTY)
    val rssi: StateFlow<RssiHistory> = _rssi.asStateFlow()

    /** Which devices have a coloured line in the graph. A row's marker shows its device's colour. */
    private val _colours = MutableStateFlow(RssiColours.EMPTY)
    val colours: StateFlow<RssiColours> = _colours.asStateFlow()

    /** Gives the device's line a colour, or makes it grey again. */
    fun toggleColour(device: Advertisement) = _colours.update { it.toggle(device.id) }

    /** The session the user opened with Connect; null when none is open. */
    val session: StateFlow<OpenSession?> = container.deviceSession.state

    /** Connect is allowed when the app is registered with the selected device, nothing else is running, and the loop is stopped. */
    val canConnect: StateFlow<Boolean> =
        combine(selected, container.commands.isBusy, container.loop.state) { device, busy, loop -> device?.registered != null && !busy && !loop.isRunning }
            .stateIn(viewModelScope, SharingStarted.Eagerly, false)
    val isBusy: StateFlow<Boolean> = container.commands.isBusy

    fun connect() = viewModelScope.launch { container.commands.connect() }

    /** The time of the last sample of the device list, which the ages and the time since the last packet count from. */
    private val _sampledMillis = MutableStateFlow(System.currentTimeMillis())
    val sampledMillis: StateFlow<Long> = _sampledMillis.asStateFlow()

    /**
     * The ids of the devices whose rows show the advertisement summary. Any
     * number of rows can be expanded, and expansion does not change the
     * selection. The set holds the device id and not the platform id,
     * because the scanner keeps a recognized device under one id when its
     * address changes.
     */
    private val _expanded = MutableStateFlow<Set<String>>(emptySet())
    val expanded: StateFlow<Set<String>> = _expanded.asStateFlow()

    /** Expands the device's row, or collapses it when it is expanded. */
    fun toggleExpanded(device: Advertisement) = _expanded.update { if (device.id in it) it - device.id else it + device.id }

    /** The id of the device that the advertisement pages show. */
    private val _advertisementId = MutableStateFlow<String?>(null)

    /** The latest advertisement of the device that the advertisement pages show; null while it is not in the device list. */
    val advertisement: StateFlow<Advertisement?> =
        combine(devices, _advertisementId) { list, id -> list.firstOrNull { it.id == id } }
            .stateIn(viewModelScope, SharingStarted.Eagerly, null)

    /**
     * Opens the decoded or the raw advertisement page of [device]. The
     * selection is not changed, so the pages can show any listed device.
     */
    fun openAdvertisement(device: Advertisement, raw: Boolean) {
        _advertisementId.value = device.id
        openAdvertisement(raw)
    }

    /**
     * Opens the decoded or the raw advertisement page of the device that the
     * pages show. From one of the two, it replaces the open one, so that
     * Back returns to the page the two were opened from.
     */
    fun openAdvertisement(raw: Boolean) {
        val screen = if (raw) Screen.AdvertisementRaw else Screen.Advertisement
        val stack = _stack.value
        _stack.value = if (stack.last() == Screen.Advertisement || stack.last() == Screen.AdvertisementRaw) stack.dropLast(1) + screen else stack + screen
    }

    /**
     * Writes [text] to a file named for the time, in the `advertisement`
     * directory of [cacheDir], and returns the file. The directory holds one
     * file, because an export first deletes the file of the export before
     * it. A failure becomes an error toast, and null is returned.
     */
    suspend fun exportAdvertisement(cacheDir: File, text: String): File? =
        try {
            withContext(Dispatchers.IO) {
                val directory = File(cacheDir, "advertisement")
                directory.deleteRecursively()
                directory.mkdirs()
                File(directory, AdvertisementBreakout.fileName(Instant.now())).also { it.writeText(text, Charsets.UTF_8) }
            }
        } catch (e: IOException) {
            container.toasts.error(describe(e))
            null
        }

    fun disconnect() = viewModelScope.launch { container.commands.disconnect() }

    /**
     * The open pages. The last one is shown, and Back removes it. The app
     * opens on the page of the registered device it last worked with. With no
     * such device it opens on the device list.
     */
    private val _stack = MutableStateFlow(
        if (container.selection.state.value?.registered != null) listOf(Screen.Devices, Screen.Device) else listOf<Screen>(Screen.Devices),
    )
    val stack: StateFlow<List<Screen>> = _stack.asStateFlow()

    fun open(screen: Screen) {
        _stack.value = _stack.value + screen
    }

    fun back() {
        if (_stack.value.size > 1) _stack.value = _stack.value.dropLast(1)
    }

    fun start() {
        viewModelScope.launch {
            try {
                container.scanner.start()
            } catch (e: Exception) {
                _scanFailure.value = describe(e)
                return@launch
            }
            val anonymous = BlueConnectConstants.ANONYMOUS_DEVICE_NAME
            while (true) {
                val devices = container.scanner.peripherals.sortedWith(
                    compareBy<Advertisement> { it.localName == anonymous }
                        .thenBy { if (it.localName == anonymous) "" else it.localName }
                        .thenBy { it.id },
                )
                _devices.value = devices
                _sampledMillis.value = System.currentTimeMillis()
                // add returns the same history until a second has passed, so
                // the graph is drawn once a second and not at every sample.
                _rssi.update { history ->
                    history.add(System.currentTimeMillis(), devices.map { RssiHistory.Heard(it.id, it.rssi.valueDbm, it.timestampMillis) })
                }
                container.selection.refreshModel()
                delay(500)
            }
        }
    }

    /**
     * True when the device's advertised token for the tier's slot verifies
     * under this app's token key for that device and slot. Only a device that
     * has this app's key pinned in the slot can produce the token. The registration
     * stored in the app is not consulted, so a slot that was cleared or taken
     * by another client is not marked.
     */
    fun verifies(device: Advertisement, tier: Tier): Boolean {
        val slot = if (tier == Tier.LOW) 0 else 1
        return container.scanner.identityKeys.any { it.deviceId == device.id && it.slot == slot && it.matches(device.identityTokens) }
    }

    /** The name in the app's record of the device; null when it has none. */
    fun recordedName(device: Advertisement): String? = container.registrations.device(device.id)?.name

    /** Selects the device and opens its page. */
    fun select(device: Advertisement) {
        container.selection.select(device.id, device.localName)
        _stack.value = listOf(Screen.Devices, Screen.Device)
    }
}

/** The Security and Commands pages: the registrations with the selected device and the command actions, per tier. */
class NoiseViewModel(private val container: AppContainer) : ViewModel() {
    val selected: StateFlow<Selection?> = container.selection.state
    val registerResult: StateFlow<Map<Tier, String>> = container.commands.registerResult
    val isBusy: StateFlow<Boolean> = container.commands.isBusy

    /** Commands and registration are allowed when a device is selected, nothing else is running, and the loop is stopped. */
    val canRun: StateFlow<Boolean> =
        combine(selected, isBusy, container.loop.state) { device, busy, loop -> device != null && !busy && !loop.isRunning }
            .stateIn(viewModelScope, SharingStarted.Eagerly, false)

    /** A QR can be scanned with no device selected, because an SGNK1 credential names its device. */
    val canScan: StateFlow<Boolean> =
        combine(isBusy, container.loop.state) { busy, loop -> !busy && !loop.isRunning }
            .stateIn(viewModelScope, SharingStarted.Eagerly, false)

    /**
     * The advertising interval in milliseconds that the next Write sends, per
     * tier page. A Read or a Write replaces it with the interval the device
     * returned.
     */
    private val _intervalInput = MutableStateFlow(Tier.entries.associateWith { "100" })
    val intervalInput: StateFlow<Map<Tier, String>> = _intervalInput.asStateFlow()

    fun setIntervalInput(tier: Tier, value: String) {
        _intervalInput.value = _intervalInput.value + (tier to value)
    }

    /** A scanned SGNK1 or SGNE1 payload for the tier's card. */
    fun provision(tier: Tier, text: String) = viewModelScope.launch { container.commands.provision(tier, text) }

    fun register(tier: Tier) = viewModelScope.launch { container.commands.register(tier) }

    fun unregister(tier: Tier) = viewModelScope.launch { container.commands.unregister(tier) }

    fun readTemperature(tier: Tier) = viewModelScope.launch {
        // The sensor's step is 0.25 °C, which two decimal places show.
        container.commands.run(tier) { it.getTemperature() }?.let { container.toasts.info(String.format(Locale.ROOT, "Temperature %.2f °C", it)) }
    }

    fun readInterval(tier: Tier) = viewModelScope.launch {
        container.commands.run(tier) { it.getAdvertisingInterval() }?.let {
            setIntervalInput(tier, it.toString())
            container.toasts.info("Advertising interval $it ms")
        }
    }

    /**
     * The device holds the limits and refuses a value outside them. Only text
     * that is not a whole number is refused here, because it cannot be sent.
     */
    fun writeInterval(tier: Tier) = viewModelScope.launch {
        val milliseconds = intervalInput.value[tier]?.trim()?.toIntOrNull()
        if (milliseconds == null || milliseconds < 0) {
            container.toasts.error("The advertising interval must be a whole number of milliseconds.")
            return@launch
        }
        container.commands.run(tier) { it.setAdvertisingInterval(milliseconds) }?.let {
            setIntervalInput(tier, it.toString())
            container.toasts.info("Advertising interval is now $it ms")
        }
    }
}

/** The Soak test page: the Start and Stop buttons, the totals of the loop, the graph of its samples, and the two files the page shares. */
class LoopViewModel(private val container: AppContainer) : ViewModel() {
    val state: StateFlow<LoopState> = container.loop.state
    val selected: StateFlow<Selection?> = container.selection.state

    /**
     * The finished cycles of the run. The loop publishes a state every
     * second for the elapsed time, and the list in it is a new object only
     * when a cycle has finished, so this flow has a new value once for each
     * cycle and the graph is not drawn again for the clock.
     */
    val samples: StateFlow<List<SoakSample>> =
        container.loop.state.map { it.samples }.distinctUntilChanged().stateIn(viewModelScope, SharingStarted.Eagerly, container.loop.state.value.samples)

    /** Which of the two graphs the page shows. The shared image is of the same one. */
    private val _view = MutableStateFlow(SoakView.OVER_THE_RUN)
    val view: StateFlow<SoakView> = _view.asStateFlow()

    /** The column of the graph that the user tapped, or null. */
    private val _selectedColumn = MutableStateFlow<Int?>(null)
    val selectedColumn: StateFlow<Int?> = _selectedColumn.asStateFlow()

    init {
        // A new run starts with an empty list, and the column that was
        // selected in the last run is not a column of this one.
        viewModelScope.launch {
            samples.collect { if (it.isEmpty()) _selectedColumn.value = null }
        }
    }

    fun start() = viewModelScope.launch { container.loop.start() }

    fun stop() = viewModelScope.launch { container.loop.stop() }

    fun show(view: SoakView) {
        _view.value = view
    }

    /** Selects a column of the graph. A tap on the selected column clears the selection. */
    fun selectColumn(column: Int) = _selectedColumn.update { if (it == column) null else column }

    /**
     * Writes a file of the run to the `soak` directory of [cacheDir] and
     * returns it. The file is named for the start of the run, with
     * [extension]. [content] is given the run and the graph the page shows,
     * and returns the bytes of the file. It is called on `Dispatchers.IO`,
     * because the image of a long run takes time to draw. The directory has
     * one file, because an export first deletes the file of the export
     * before it. With no run started, null is returned. A failure becomes an
     * error toast, and null is returned.
     */
    suspend fun export(cacheDir: File, extension: String, content: (LoopState, SoakView) -> ByteArray): File? {
        val run = state.value
        val shown = view.value
        val started = run.startedMillis ?: return null
        return try {
            withContext(Dispatchers.IO) {
                val directory = File(cacheDir, "soak")
                directory.deleteRecursively()
                directory.mkdirs()
                File(directory, SoakChart.fileName(Instant.ofEpochMilli(started), extension)).also { it.writeBytes(content(run, shown)) }
            }
        } catch (e: IOException) {
            container.toasts.error(describe(e))
            null
        }
    }
}

/** The Firmware page. */
class UpdateViewModel(private val container: AppContainer) : ViewModel() {
    val state: StateFlow<UpdateState> = container.updater.state
    val selected: StateFlow<Selection?> = container.selection.state

    /** An update needs a high privilege registration with the selected device, and nothing else running. */
    val canRun: StateFlow<Boolean> =
        combine(selected, container.commands.isBusy, container.loop.state) { device, busy, loop ->
            device?.registered?.high != null && !busy && !loop.isRunning
        }.stateIn(viewModelScope, SharingStarted.Eagerly, false)

    fun choose(name: String, bytes: ByteArray) = container.updater.choose(name, bytes)

    fun readVersion() = viewModelScope.launch { container.updater.readVersion() }

    fun start() = viewModelScope.launch { container.updater.start() }

    fun cancel() = container.updater.cancel()
}

/** The link log card of a device's page. */
class LinkLogViewModel(private val container: AppContainer) : ViewModel() {
    val state: StateFlow<LinkCaptureState> = container.linkCapture.state

    fun setEnabled(enabled: Boolean) = container.linkCapture.setEnabled(enabled)

    fun setCapacity(capacity: Int) = container.linkCapture.setCapacity(capacity)

    fun clear() = container.linkCapture.clear()

    /**
     * Writes the lines to a file named for the time, in the `link-log`
     * directory of [cacheDir], and returns the file. The directory holds one
     * file, because an export first deletes the file of the export before
     * it. A failure becomes an error toast, and null is returned.
     */
    suspend fun export(cacheDir: File): File? =
        try {
            withContext(Dispatchers.IO) {
                val directory = File(cacheDir, "link-log")
                directory.deleteRecursively()
                directory.mkdirs()
                File(directory, LinkCapture.fileName(Instant.now())).also { it.writeBytes(container.linkCapture.export()) }
            }
        } catch (e: IOException) {
            container.toasts.error(describe(e))
            null
        }
}

/** A group of MCUmgr commands, as the MCUmgr page lists it. */
class CommandGroup(val name: String, val commands: List<McuMgrCommand>)

data class McuMgrState(
    /** The groups to list: the app's commands in the groups the device serves. */
    val groups: List<CommandGroup> = emptyList(),
    val isReadingGroups: Boolean = false,
    /** The command whose page is open. */
    val command: McuMgrCommand? = null,
    /** What the user typed for each parameter of [command], by parameter name. */
    val inputs: Map<String, String> = emptyMap(),
    val isRunning: Boolean = false,
    /** The line under the Run button: the command's text, or the failure. */
    val status: String = "",
    val report: Report? = null,
)

/** The MCUmgr page and the page of one MCUmgr command. */
class McuMgrViewModel(private val container: AppContainer) : ViewModel() {
    private val _state = MutableStateFlow(McuMgrState(groups = groups(null)))
    val state: StateFlow<McuMgrState> = _state.asStateFlow()
    val selected: StateFlow<Selection?> = container.selection.state

    /** A command needs a high privilege registration with the selected device, and nothing else running. */
    val canRun: StateFlow<Boolean> =
        combine(selected, container.commands.isBusy, container.loop.state) { device, busy, loop ->
            device?.registered?.high != null && !busy && !loop.isRunning
        }.stateIn(viewModelScope, SharingStarted.Eagerly, false)

    /**
     * The groups each device served when it was last asked, by device id. A
     * device with no enumeration group has no entry, and all the app's
     * groups are listed for it.
     */
    private val served = mutableMapOf<String, Set<Int>>()

    init {
        // New firmware may serve other groups, so a finished update empties
        // the record.
        viewModelScope.launch {
            var wasRunning = false
            container.updater.state.collect {
                if (wasRunning && !it.isRunning) served.clear()
                wasRunning = it.isRunning
            }
        }
    }

    /** Called when the MCUmgr page opens. The device is asked once for the groups it serves. */
    fun readGroups() = viewModelScope.launch {
        val device = selected.value
        val known = device?.let { served[it.id] }
        _state.update { it.copy(groups = groups(known)) }
        if (known != null || device?.registered?.high == null) return@launch
        val id = device.id
        _state.update { it.copy(isReadingGroups = true) }
        val result = container.mcuMgr.servedGroups()
        _state.update { it.copy(isReadingGroups = false) }
        val groups = result?.getOrNull() ?: return@launch
        served[id] = groups.toSet()
        _state.update { it.copy(groups = groups(groups.toSet())) }
    }

    fun open(group: String, name: String) {
        val command = McuMgrCommands.all.firstOrNull { it.group == group && it.name == name }
        if (command === _state.value.command) return
        _state.update { it.copy(command = command, inputs = emptyMap(), status = "", report = null) }
    }

    fun setInput(name: String, value: String) {
        _state.update { it.copy(inputs = it.inputs + (name to value)) }
    }

    fun run() = viewModelScope.launch {
        val command = _state.value.command ?: return@launch
        val arguments = mutableMapOf<String, String>()
        for (parameter in command.parameters) {
            val typed = _state.value.inputs[parameter.name]?.trim().orEmpty()
            if (typed.isNotEmpty()) {
                arguments[parameter.name] = typed
            } else if (!parameter.optional) {
                _state.update { it.copy(status = "Enter the ${parameter.name}.", report = null) }
                return@launch
            }
        }
        _state.update { it.copy(isRunning = true, status = "", report = null) }
        val result = container.mcuMgr.run(command, arguments)
        _state.update { state ->
            when {
                result == null -> state.copy(isRunning = false)
                result.isSuccess -> result.getOrThrow().let { state.copy(isRunning = false, status = it.text.orEmpty(), report = it) }
                else -> state.copy(isRunning = false, status = result.exceptionOrNull()?.message.orEmpty())
            }
        }
    }

    private fun groups(served: Set<Int>?): List<CommandGroup> =
        McuMgrCommands.all
            .filter { served == null || it.groupId in served }
            .groupBy { it.group }
            .map { (name, commands) -> CommandGroup(name, commands) }
}
