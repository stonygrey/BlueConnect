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
import com.stonygrey.zaffre.domain.LoopState
import com.stonygrey.zaffre.domain.UpdateState
import com.stonygrey.zaffre.domain.describe
import kotlin.random.Random
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.launch

/** The UI state holders, one per screen, over the shared objects in [AppContainer]. */
class ZaffreViewModelFactory(private val container: AppContainer) : ViewModelProvider.Factory {
    @Suppress("UNCHECKED_CAST")
    override fun <T : ViewModel> create(modelClass: Class<T>): T =
        when (modelClass) {
            ScanViewModel::class.java -> ScanViewModel(container)
            NoiseViewModel::class.java -> NoiseViewModel(container)
            LoopViewModel::class.java -> LoopViewModel(container)
            UpdateViewModel::class.java -> UpdateViewModel(container)
            else -> throw IllegalArgumentException("Unknown ViewModel ${modelClass.name}")
        } as T
}

/** The five tabs, in the order they are shown. */
enum class AppTab(val label: String, val tag: String) {
    DEVICES("Devices", "tab-devices"),
    NOISE("Noise", "tab-noise"),
    HIGH("High", "tab-high"),
    LOW("Low", "tab-low"),
    TOOLS("Tools", "tab-tools"),
}

/**
 * The Devices tab and the open tab. The device list is sampled from the
 * scanner every 500 ms. Devices that advertise a serial number come first, by
 * name, and the rest follow by id.
 */
class ScanViewModel(private val container: AppContainer) : ViewModel() {
    private val _devices = MutableStateFlow<List<Advertisement>>(emptyList())
    val devices: StateFlow<List<Advertisement>> = _devices.asStateFlow()
    private val _scanFailure = MutableStateFlow<String?>(null)
    val scanFailure: StateFlow<String?> = _scanFailure.asStateFlow()
    val selected: StateFlow<Selection?> = container.selection.state

    /**
     * The app opens on the commands of the paired device it last worked
     * with. With no such device it opens on the device list.
     */
    private val _tab = MutableStateFlow(
        container.selection.state.value?.paired.let {
            when {
                it?.high != null -> AppTab.HIGH
                it?.low != null -> AppTab.LOW
                else -> AppTab.DEVICES
            }
        },
    )
    val tab: StateFlow<AppTab> = _tab.asStateFlow()

    fun open(tab: AppTab) {
        _tab.value = tab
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
                _devices.value = container.scanner.peripherals.sortedWith(
                    compareBy<Advertisement> { it.localName == anonymous }
                        .thenBy { if (it.localName == anonymous) "" else it.localName }
                        .thenBy { it.id },
                )
                delay(500)
            }
        }
    }

    /**
     * True when the device's advertised token for the tier's slot verifies
     * under this app's token key for that device and slot. Only a device that
     * has this app's key pinned in the slot can produce the token. The pairing
     * stored in the app is not consulted, so a slot that was cleared or taken
     * by another client is not marked.
     */
    fun verifies(device: Advertisement, tier: Tier): Boolean {
        val slot = if (tier == Tier.LOW) 0 else 1
        return container.scanner.identityKeys.any { it.deviceId == device.id && it.slot == slot && it.matches(device.identityTokens) }
    }

    /** Selects the device and opens the Noise tab, which shows the pairings with it. */
    fun select(device: Advertisement) {
        container.selection.select(device.id, device.localName)
        _tab.value = AppTab.NOISE
    }
}

/** The Noise tab and the Low and High tabs: the pairings with the selected device and the command actions, per tier. */
class NoiseViewModel(private val container: AppContainer) : ViewModel() {
    val selected: StateFlow<Selection?> = container.selection.state
    val pairResult: StateFlow<Map<Tier, String>> = container.commands.pairResult
    val ledOn: StateFlow<Map<Tier, Boolean>> = container.commands.ledOn
    val isBusy: StateFlow<Boolean> = container.commands.isBusy

    /** Commands and pairing are allowed when a device is selected, nothing else is running, and the loop is stopped. */
    val canRun: StateFlow<Boolean> =
        combine(selected, isBusy, container.loop.state) { device, busy, loop -> device != null && !busy && !loop.isRunning }
            .stateIn(viewModelScope, SharingStarted.Eagerly, false)

    /** A QR can be scanned with no device selected, because an SGNK1 credential names its device. */
    val canScan: StateFlow<Boolean> =
        combine(isBusy, container.loop.state) { busy, loop -> !busy && !loop.isRunning }
            .stateIn(viewModelScope, SharingStarted.Eagerly, false)

    private val _serialInput = MutableStateFlow(Tier.entries.associateWith { Random.nextInt(1, 65536).toString() })
    val serialInput: StateFlow<Map<Tier, String>> = _serialInput.asStateFlow()
    private val _echoInput = MutableStateFlow(Tier.entries.associateWith { "Hello, Verdigris!" })
    val echoInput: StateFlow<Map<Tier, String>> = _echoInput.asStateFlow()

    fun setSerialInput(tier: Tier, value: String) {
        _serialInput.value = _serialInput.value + (tier to value)
    }

    fun setEchoInput(tier: Tier, value: String) {
        _echoInput.value = _echoInput.value + (tier to value)
    }

    /** A scanned SGNK1 or SGNE1 payload for the tier's card. */
    fun provision(tier: Tier, text: String) = viewModelScope.launch { container.commands.provision(tier, text) }

    fun pair(tier: Tier) = viewModelScope.launch { container.commands.pair(tier) }

    fun unpair(tier: Tier) = viewModelScope.launch { container.commands.unpair(tier) }

    fun readSerial(tier: Tier) = viewModelScope.launch {
        container.commands.run(tier) { it.getSerialNumber() }?.let { container.toasts.info("Advertising as '$it'") }
    }

    fun writeSerial(tier: Tier) = viewModelScope.launch {
        val serial = serialInput.value[tier]?.trim()?.toIntOrNull()
        if (serial == null || serial !in 1..65535) {
            container.toasts.error("Serial number must be a whole number from 1 to 65535.")
            return@launch
        }
        container.commands.run(tier) { it.setSerialNumber(serial) }?.let {
            container.toasts.info("Now advertising as '$it'")
            setSerialInput(tier, Random.nextInt(1, 65536).toString())
        }
    }

    fun readLed(tier: Tier) = viewModelScope.launch { container.commands.readLed(tier) }

    fun tapLed(tier: Tier) = viewModelScope.launch { container.commands.tapLed(tier) }

    fun echo(tier: Tier) = viewModelScope.launch {
        val payload = (echoInput.value[tier] ?: "").toByteArray(Charsets.UTF_8)
        container.commands.run(tier) { it.echo(payload) }?.let { reply ->
            val text = reply.toString(Charsets.UTF_8)
            if (text.isNotEmpty()) container.toasts.info(text)
        }
    }
}

/** The soak loop card of the Tools tab. */
class LoopViewModel(private val container: AppContainer) : ViewModel() {
    val state: StateFlow<LoopState> = container.loop.state
    val selected: StateFlow<Selection?> = container.selection.state

    fun start() = viewModelScope.launch { container.loop.start() }

    fun stop() = viewModelScope.launch { container.loop.stop() }
}

/** The firmware update card of the Tools tab. */
class UpdateViewModel(private val container: AppContainer) : ViewModel() {
    val state: StateFlow<UpdateState> = container.updater.state
    val selected: StateFlow<Selection?> = container.selection.state

    /** An update needs a high privilege pairing with the selected device, and nothing else running. */
    val canRun: StateFlow<Boolean> =
        combine(selected, container.commands.isBusy, container.loop.state) { device, busy, loop ->
            device?.paired?.high != null && !busy && !loop.isRunning
        }.stateIn(viewModelScope, SharingStarted.Eagerly, false)

    fun choose(name: String, bytes: ByteArray) = container.updater.choose(name, bytes)

    fun readVersion() = viewModelScope.launch { container.updater.readVersion() }

    fun start() = viewModelScope.launch { container.updater.start() }

    fun cancel() = container.updater.cancel()
}
