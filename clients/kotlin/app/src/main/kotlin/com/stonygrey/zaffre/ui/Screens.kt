// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.SideEffect
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import android.content.Context
import android.util.Log
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.ProductConstants
import com.stonygrey.zaffre.data.Tier
import com.stonygrey.zaffre.data.TierRegistration
import com.stonygrey.zaffre.domain.DeviceModels

/**
 * The device list: the devices that are advertising, each with its name, id,
 * the tiers in which the device has this app's key pinned, and RSSI. A registered
 * device shows as the bare device name unless it is in registration mode. Tapping a row
 * selects the device and opens its page. The chevron button at the end of a
 * row expands the row to show a summary of the device's advertisement, with
 * buttons that open the advertisement pages. Selection and expansion are
 * separate: any number of rows can be expanded, and expanding a row does not
 * select its device.
 *
 * The Signal strength card is above the list while the list has a device.
 * It is outside the `LazyColumn`, so it stays in view while the list
 * scrolls, and the line of a device far down the list can be seen when its
 * marker is tapped.
 */
@Composable
fun ScanScreen(scan: ScanViewModel, modifier: Modifier = Modifier) {
    val devices by scan.devices.collectAsState()
    val selected by scan.selected.collectAsState()
    val failure by scan.scanFailure.collectAsState()
    val rssi by scan.rssi.collectAsState()
    val colours by scan.colours.collectAsState()
    val now by scan.sampledMillis.collectAsState()
    val expanded by scan.expanded.collectAsState()
    val series = rssiSeriesColours()
    val context = LocalContext.current
    val build = remember(context) { buildLabel(context) }
    Box(modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().padding(16.dp)) {
            if (devices.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    if (failure != null) {
                        Text(failure!!)
                    } else {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            CircularProgressIndicator()
                            Text("Scanning for ${ProductConstants.DEVICE_NAME} devices…", Modifier.padding(top = 8.dp))
                        }
                    }
                }
            } else {
                RssiCard(rssi, colours)
                // A LazyColumn keeps its first visible row in place when a
                // row is inserted above it. A device that sorts first, such
                // as one that has started to advertise its serial number,
                // would then be above the top of a list taller than the
                // screen. A list at its top is kept at its top, so that the
                // new row is shown.
                val listState = rememberLazyListState()
                SideEffect {
                    if (listState.firstVisibleItemIndex == 0 && listState.firstVisibleItemScrollOffset == 0) listState.requestScrollToItem(0)
                }
                LazyColumn(Modifier.padding(top = 4.dp), state = listState) {
                    items(devices, key = { it.id }) { device ->
                        DeviceRow(
                            device, scan.recordedName(device), scan.verifies(device, Tier.LOW), scan.verifies(device, Tier.HIGH),
                            isSelected = device.id == selected?.id,
                            isExpanded = device.id in expanded,
                            lineColour = colours.slotOf(device.id)?.let { series[it] },
                            onToggleColour = { scan.toggleColour(device) },
                            onToggleExpanded = { scan.toggleExpanded(device) },
                            onSelect = { scan.select(device) },
                        ) {
                            AdvertisementSummary(
                                device, now,
                                onRaw = { scan.openAdvertisement(device, raw = true) },
                                onAllFields = { scan.openAdvertisement(device, raw = false) },
                            )
                        }
                    }
                }
            }
        }
        Text(
            build,
            Modifier.align(Alignment.BottomStart).padding(start = 12.dp, bottom = 6.dp).testTag("build-label"),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/**
 * One row of the device list. [lineColour] is the colour of the device's
 * line in the signal strength graph, or null while the line is grey. The
 * marker at the start of the row shows it and calls [onToggleColour].
 *
 * The row body, with the title and the line under it, calls [onSelect]. The
 * chevron button at the end of the row calls [onToggleExpanded], and while
 * [isExpanded] is true the row shows [summary] under the body. The body and
 * the button are separate click targets, so a tap on the body never expands
 * the row and a tap on the button never selects the device. The button has
 * no Material 3 disclosure component to use, so it is an [IconButton] with
 * the expand and collapse semantics actions, and [AnimatedVisibility] shows
 * the summary.
 */
@Composable
internal fun DeviceRow(
    device: Advertisement, recordedName: String?, registeredLow: Boolean, registeredHigh: Boolean,
    isSelected: Boolean, isExpanded: Boolean, lineColour: Color?,
    onToggleColour: () -> Unit, onToggleExpanded: () -> Unit, onSelect: () -> Unit,
    summary: @Composable () -> Unit,
) {
    Card(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
        // The marker and the chevron button are 48 dp high. The body has
        // 10 dp above and below its two lines of text, so the row is as high
        // as the two lines and 20 dp.
        Row(Modifier.padding(end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            val title = DeviceModels.title(device.localName, device.model, recordedName)
            RssiMarker(title, lineColour, onToggleColour)
            Column(Modifier.weight(1f).testTag("device-row").clickable(onClick = onSelect).padding(vertical = 10.dp)) {
                // A row whose title does not have the kit's name shows it before the id.
                val kit = DeviceModels.name(device.model).takeIf { title == device.localName }
                Text(title, Modifier.testTag("device-name"), style = MaterialTheme.typography.titleMedium)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        listOfNotNull(kit, device.id).joinToString(", "), Modifier.weight(1f, fill = false),
                        style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                    if (registeredHigh) Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "registered: high", Modifier.size(18.dp), tint = Color(0xFF2E7D32))
                    if (registeredLow) Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "registered: low", Modifier.size(18.dp), tint = Color(0xFF2E7D32))
                    if (!device.isConnectable) Text("not connectable", Modifier.padding(start = 6.dp), style = MaterialTheme.typography.labelSmall, color = Color(0xFFEF6C00))
                    Text("${device.rssi.valueDbm} dBm", Modifier.padding(start = 6.dp), style = MaterialTheme.typography.labelMedium)
                }
            }
            if (isSelected) Icon(Icons.Filled.Check, contentDescription = "selected", Modifier.padding(start = 4.dp))
            IconButton(
                onClick = onToggleExpanded,
                modifier = Modifier.testTag("adv-toggle").semantics {
                    stateDescription = if (isExpanded) "Expanded" else "Collapsed"
                    if (isExpanded) collapse { onToggleExpanded(); true } else expand { onToggleExpanded(); true }
                },
            ) {
                Icon(if (isExpanded) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, contentDescription = "Show advertisement")
            }
        }
        AnimatedVisibility(isExpanded) { summary() }
    }
}

/**
 * A device's page: the Connect button, one row for each of the device's
 * sections, and the link log card. A row shows its section's title and a
 * description of it.
 */
@Composable
fun DeviceScreen(scan: ScanViewModel, linkLog: LinkLogViewModel, modifier: Modifier = Modifier) {
    val selected by scan.selected.collectAsState()
    val registered = selected?.registered
    val session by scan.session.collectAsState()
    val canConnect by scan.canConnect.collectAsState()
    val isBusy by scan.isBusy.collectAsState()
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (selected == null) {
            Text("No device is selected. Select one in the device list.", style = MaterialTheme.typography.bodyMedium)
            return@Column
        }
        // The Connect or Disconnect button, and a line that says what
        // commands do in the present state.
        val open = session?.takeIf { it.deviceId == selected?.id }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            if (open != null) {
                OutlinedButton(onClick = { scan.disconnect() }, enabled = !isBusy, modifier = Modifier.testTag("disconnect")) { Text("Disconnect") }
            } else {
                Button(onClick = { scan.connect() }, enabled = canConnect, modifier = Modifier.testTag("connect")) { Text("Connect") }
            }
            Text(
                if (open != null) "Connected, ${open.tier.key} privilege. Commands use this session." else "Not connected. Each command connects for itself.",
                Modifier.weight(1f).padding(start = 12.dp).testTag("connection"),
                style = MaterialTheme.typography.bodySmall,
            )
        }
        Card(Modifier.fillMaxWidth()) {
            SectionRow("Security", "Register or provision each privilege tier.", "section-security") { scan.open(Screen.Security) }
            HorizontalDivider()
            SectionRow("Commands", "Run the temperature and advertising interval commands at either tier.", "section-commands") { scan.open(Screen.Commands) }
            HorizontalDivider()
            SectionRow("Firmware", "Update the device's firmware.", "section-firmware") { scan.open(Screen.Firmware) }
            HorizontalDivider()
            SectionRow("MCUmgr", "Run MCUmgr commands on the device.", "section-mcumgr") { scan.open(Screen.McuMgr) }
            HorizontalDivider()
            SectionRow("Soak test", "Connect, send an MCUmgr echo, and disconnect, repeatedly.", "section-soak") { scan.open(Screen.Soak) }
        }
        if (registered?.high == null) {
            Text("Firmware and MCUmgr need a high privilege registration with the device.", style = MaterialTheme.typography.bodySmall)
        }
        LinkLogCard(linkLog)
    }
}

/** A row that opens a page: a title, a description under it, and an arrow. */
@Composable
internal fun SectionRow(title: String, description: String, tag: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).testTag(tag).padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            if (description.isNotEmpty()) Text(description, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** The Security page: the app's registrations with the selected device, one card per tier, High first. */
@Composable
fun SecurityScreen(noise: NoiseViewModel, scan: ScanViewModel, modifier: Modifier = Modifier) {
    val selected by noise.selected.collectAsState()
    val devices by scan.devices.collectAsState()
    // The selected device's entry in the scan list, when it is advertising.
    val advertising = devices.any { it.id == selected?.id }
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Noise XX link security; each tier is enabled independently.")
        Text("Register: Mutual key pinning, confirmed with the board's button.", style = MaterialTheme.typography.bodySmall)
        RegistrationCard(noise, Tier.HIGH, advertising)
        RegistrationCard(noise, Tier.LOW, advertising)
    }
}

@Composable
private fun RegistrationCard(noise: NoiseViewModel, tier: Tier, advertising: Boolean) {
    val selected by noise.selected.collectAsState()
    val registerResult by noise.registerResult.collectAsState()
    val canRun by noise.canRun.collectAsState()
    val canScan by noise.canScan.collectAsState()
    val registration = selected?.registered?.get(tier)
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val state = registration?.origin?.label ?: "Unsecured"
            Text("${tier.title}: $state", Modifier.testTag("title-${tier.key}"), style = MaterialTheme.typography.titleMedium)
            Text(status(registration, tier, advertising), Modifier.testTag("status-${tier.key}"), style = MaterialTheme.typography.bodySmall)
            if (registration != null) {
                OutlinedButton(onClick = { noise.unregister(tier) }, enabled = canRun, modifier = Modifier.testTag("unregister-${tier.key}")) { Text("Unregister") }
            } else {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Button(onClick = { noise.register(tier) }, enabled = canRun, modifier = Modifier.testTag("register-${tier.key}")) { Text("Register") }
                    Text(
                        "Confirm with ${DeviceModels.confirmButton(tier)}",
                        Modifier.padding(start = 12.dp).testTag("confirm-${tier.key}"),
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                HorizontalDivider()
                val context = LocalContext.current
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedButton(
                        onClick = { scanQr(context) { noise.provision(tier, it) } },
                        enabled = canScan,
                        modifier = Modifier.testTag("scan-${tier.key}"),
                    ) { Text("Scan QR") }
                    Text("Provision from the QR created over USB, or an enrollment card.", Modifier.padding(start = 12.dp), style = MaterialTheme.typography.bodySmall)
                }
            }
            val result = registerResult[tier] ?: ""
            if (result.isNotEmpty()) Text(result, Modifier.testTag("result-${tier.key}"), style = MaterialTheme.typography.bodySmall)
        }
    }
}

/**
 * Google's code scanner: Play services supply the camera UI and the decoding,
 * so the app needs neither a camera permission nor a scanning library.
 */
private fun scanQr(context: Context, onScanned: (String) -> Unit) {
    val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
    GmsBarcodeScanning.getClient(context, options).startScan()
        .addOnSuccessListener { barcode -> barcode.rawValue?.let(onScanned) }
        .addOnFailureListener { e -> Log.w("Zaffre", "QR scan failed.", e) }
}

/**
 * The scanner lists a device under its device id only when its tokens match one
 * of the app's registrations. A registered device in the scan list is therefore one the
 * app can open a session with.
 */
private fun status(registration: TierRegistration?, tier: Tier, advertising: Boolean): String {
    if (registration == null) return "Not registered (${tier.key}). Register to run this page's commands"
    if (advertising) return "Sessions are encrypted."
    return "Registered (${tier.key}), but the device is not advertising to this app. It may be out of range, or it may have been reset. Unregister to start over."
}

/**
 * The Commands page: the Temperature and Advertising interval cards, run under
 * the tier chosen at the top. The device enforces the tier, so on Low the
 * advertising interval commands come back `PERMISSION_DENIED`. A card's bar is
 * blue when the chosen tier may run its commands and red when the device will
 * refuse them.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CommandsScreen(noise: NoiseViewModel, modifier: Modifier = Modifier) {
    val selected by noise.selected.collectAsState()
    // The page opens on the high tier, unless the app is registered with the
    // device in the low tier only.
    var tier by rememberSaveable { mutableStateOf(if (selected?.registered?.low != null && selected?.registered?.high == null) Tier.LOW else Tier.HIGH) }
    val canRun by noise.canRun.collectAsState()
    val intervalInput by noise.intervalInput.collectAsState()
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            listOf(Tier.HIGH, Tier.LOW).forEachIndexed { index, entry ->
                SegmentedButton(
                    selected = tier == entry,
                    onClick = { tier = entry },
                    shape = SegmentedButtonDefaults.itemShape(index, 2),
                    modifier = Modifier.testTag("tier-${entry.key}"),
                ) { Text(entry.title) }
            }
        }
        Card(Modifier.fillMaxWidth()) {
            Row(Modifier.privilegeBar(permitted = true).padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Temperature", Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                OutlinedButton(onClick = { noise.readTemperature(tier) }, enabled = canRun, modifier = Modifier.testTag("temperature-read-${tier.key}")) { Text("Read") }
            }
        }
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.privilegeBar(permitted = tier == Tier.HIGH).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Advertising interval", style = MaterialTheme.typography.titleMedium)
                OutlinedTextField(
                    value = intervalInput[tier] ?: "",
                    onValueChange = { noise.setIntervalInput(tier, it) },
                    label = { Text("Milliseconds") },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().testTag("interval-input-${tier.key}"),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { noise.readInterval(tier) }, enabled = canRun, modifier = Modifier.testTag("interval-read-${tier.key}")) { Text("Read") }
                    OutlinedButton(onClick = { noise.writeInterval(tier) }, enabled = canRun, modifier = Modifier.testTag("interval-write-${tier.key}")) { Text("Write") }
                }
            }
        }
    }
}

/**
 * Draws a 4 dp bar down the left edge of a card's content. The card clips it to
 * its rounded shape.
 */
private fun Modifier.privilegeBar(permitted: Boolean): Modifier = fillMaxWidth().drawBehind {
    drawRect(if (permitted) Color(0xFF0014A8) else Color(0xFFC62828), size = Size(4.dp.toPx(), size.height))
}

/** The Firmware page: the firmware update card. */
@Composable
fun FirmwareScreen(update: UpdateViewModel, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        UpdateCard(update)
    }
}

/**
 * The Soak test page: the Start and Stop buttons, the Connect time card with
 * the graph of the run, and the counters of the loop.
 */
@Composable
fun SoakScreen(loop: LoopViewModel, modifier: Modifier = Modifier) {
    val state by loop.state.collectAsState()
    val selected by loop.selected.collectAsState()
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(if (state.isRunning) "Connection soak test (running)" else "Connection soak test", style = MaterialTheme.typography.titleMedium)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { loop.start() }, enabled = !state.isRunning && selected != null, modifier = Modifier.testTag("loop-start")) { Text("Start") }
                    OutlinedButton(onClick = { loop.stop() }, enabled = state.isRunning, modifier = Modifier.testTag("loop-stop")) { Text("Stop") }
                }
                Text("Each cycle connects, sends an MCUmgr echo, and disconnects. It needs the high-tier registration.", style = MaterialTheme.typography.bodySmall)
            }
        }
        SoakChartCard(loop)
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val started = state.startedMillis != null
                fun ms(value: Double?) = value?.let { "%.0f ms".format(it) } ?: "—"
                StatRow("Device", state.deviceName.ifEmpty { "—" }, "loop-device")
                StatRow("Tests", if (started) state.tests.toString() else "—", "loop-tests")
                StatRow("Connection failures", if (started) state.connectionFailures.toString() else "—", "loop-connection-failures")
                StatRow("Command failures", if (started) state.commandFailures.toString() else "—", "loop-command-failures")
                StatRow("Min connect", ms(state.minConnectMs), "loop-min")
                StatRow("Average connect", ms(state.avgConnectMs), "loop-avg")
                StatRow("Max connect", ms(state.maxConnectMs), "loop-max")
                StatRow("Elapsed", if (started) "%02d:%02d:%02d".format(state.elapsedSeconds / 3600, state.elapsedSeconds % 3600 / 60, state.elapsedSeconds % 60) else "—", "loop-elapsed")
            }
        }
    }
}

@Composable
private fun StatRow(label: String, value: String, tag: String) {
    Row(Modifier.fillMaxWidth()) {
        Text(label, Modifier.weight(1f))
        Text(value, Modifier.testTag(tag), fontFamily = FontFamily.Monospace)
    }
}
