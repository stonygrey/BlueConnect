// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import android.content.Context
import android.util.Log
import androidx.compose.material3.HorizontalDivider
import androidx.compose.ui.platform.LocalContext
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.stonygrey.blueconnect.abstractions.Advertisement
import androidx.compose.foundation.shape.RoundedCornerShape
import com.stonygrey.zaffre.data.Tier
import com.stonygrey.zaffre.data.TierPairing

/**
 * The device selected on the Devices tab, which this tab's commands go to.
 * The line is empty when no device is selected, and keeps its height so that
 * the content below it does not move.
 */
@Composable
internal fun DeviceHeader(selected: com.stonygrey.zaffre.data.Selection?) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(selected?.name ?: " ", Modifier.testTag("selected-name"), style = MaterialTheme.typography.headlineSmall)
        if (selected != null) {
            val paired = selected.paired != null
            Chip(if (paired) "paired" else "selected", if (paired) Color(0xFF2E7D32) else Color(0xFF1565C0), "selected-state")
        }
    }
}

@Composable
private fun Chip(text: String, color: Color, tag: String) {
    Text(
        text,
        Modifier.padding(start = 8.dp).background(color.copy(alpha = 0.2f), RoundedCornerShape(50)).padding(horizontal = 8.dp, vertical = 2.dp).testTag(tag),
        style = MaterialTheme.typography.labelSmall,
    )
}

/**
 * The Devices tab: the devices that are advertising, each with its name, id,
 * the tiers in which the device has this app's key pinned, and RSSI. A paired device shows as "Verdigris" unless it is in pairing mode.
 * Tapping a row selects the device and opens the Noise tab.
 */
@Composable
fun ScanScreen(scan: ScanViewModel, modifier: Modifier = Modifier) {
    val devices by scan.devices.collectAsState()
    val selected by scan.selected.collectAsState()
    val failure by scan.scanFailure.collectAsState()
    val context = LocalContext.current
    val build = remember(context) { buildLabel(context) }
    Box(modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().padding(16.dp)) {
            Text("Select a device", style = MaterialTheme.typography.headlineSmall)
            if (devices.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    if (failure != null) {
                        Text(failure!!)
                    } else {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            CircularProgressIndicator()
                            Text("Scanning for Verdigris devices…", Modifier.padding(top = 8.dp))
                        }
                    }
                }
            } else {
                LazyColumn {
                    items(devices, key = { it.id }) { device ->
                        DeviceRow(device, scan.verifies(device, Tier.LOW), scan.verifies(device, Tier.HIGH), device.id == selected?.id) { scan.select(device) }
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

@Composable
private fun DeviceRow(device: Advertisement, pairedLow: Boolean, pairedHigh: Boolean, isSelected: Boolean, onClick: () -> Unit) {
    Card(Modifier.fillMaxWidth().padding(vertical = 4.dp).testTag("device-row").clickable(onClick = onClick)) {
        Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(device.localName, Modifier.testTag("device-name"), style = MaterialTheme.typography.titleMedium)
                Text(device.id, style = MaterialTheme.typography.bodySmall)
            }
            if (pairedHigh) Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "paired: high", tint = Color(0xFF2E7D32))
            if (pairedLow) Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "paired: low", tint = Color(0xFF2E7D32))
            if (!device.isConnectable) Text("not connectable", style = MaterialTheme.typography.labelSmall, color = Color(0xFFEF6C00))
            Text("${device.rssi.valueDbm} dBm", Modifier.padding(start = 8.dp), style = MaterialTheme.typography.labelMedium)
            if (isSelected) Icon(Icons.Filled.Check, contentDescription = "selected", Modifier.padding(start = 4.dp))
        }
    }
}

/** The Noise tab: the app's pairings with the selected device, one card per tier, High first. */
@Composable
fun NoiseScreen(noise: NoiseViewModel, scan: ScanViewModel, modifier: Modifier = Modifier) {
    val selected by noise.selected.collectAsState()
    val devices by scan.devices.collectAsState()
    // The selected device's entry in the scan list, when it is advertising.
    val advertising = devices.any { it.id == selected?.id }
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        DeviceHeader(selected)
        Text("Noise XX link security; each tier is enabled independently.")
        Text("Pair: Mutual key pinning, confirmed with the board's button.", style = MaterialTheme.typography.bodySmall)
        PairingCard(noise, Tier.HIGH, advertising)
        PairingCard(noise, Tier.LOW, advertising)
    }
}

@Composable
private fun PairingCard(noise: NoiseViewModel, tier: Tier, advertising: Boolean) {
    val selected by noise.selected.collectAsState()
    val pairResult by noise.pairResult.collectAsState()
    val canRun by noise.canRun.collectAsState()
    val canScan by noise.canScan.collectAsState()
    val pairing = selected?.paired?.get(tier)
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val state = pairing?.origin?.label ?: "Unsecured"
            Text("${tier.title}: $state", Modifier.testTag("title-${tier.key}"), style = MaterialTheme.typography.titleMedium)
            Text(status(pairing, tier, advertising), Modifier.testTag("status-${tier.key}"), style = MaterialTheme.typography.bodySmall)
            if (pairing != null) {
                OutlinedButton(onClick = { noise.unpair(tier) }, enabled = canRun, modifier = Modifier.testTag("unpair-${tier.key}")) { Text("Unpair") }
            } else {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Button(onClick = { noise.pair(tier) }, enabled = canRun, modifier = Modifier.testTag("pair-${tier.key}")) { Text("Pair") }
                    Text("Confirm with ${tier.button}", Modifier.padding(start = 12.dp), style = MaterialTheme.typography.bodySmall)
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
            val result = pairResult[tier] ?: ""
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
 * of the app's pairings. A paired device in the scan list is therefore one the
 * app can open a session with.
 */
private fun status(pairing: TierPairing?, tier: Tier, advertising: Boolean): String {
    if (pairing == null) return "Not paired (${tier.key}). Pair to run this page's commands"
    if (advertising) return "Sessions are encrypted."
    return "Paired (${tier.key}), but the device is not advertising to this app. It may be out of range, or it may have been reset. Unpair to start over."
}

/**
 * The Low and High tabs: the serial number and Echo cards. The device enforces
 * the tier, so on Low the serial number commands come back `PERMISSION_DENIED`.
 * A card's bar is blue when this tab's tier may run its commands and red when
 * the device will refuse them.
 */
@Composable
fun CommandsScreen(noise: NoiseViewModel, tier: Tier, modifier: Modifier = Modifier) {
    val selected by noise.selected.collectAsState()
    val canRun by noise.canRun.collectAsState()
    val serialInput by noise.serialInput.collectAsState()
    val echoInput by noise.echoInput.collectAsState()
    // val ledOn by noise.ledOn.collectAsState()
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        DeviceHeader(selected)
        Text(tier.title, style = MaterialTheme.typography.titleLarge)
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.privilegeBar(permitted = tier == Tier.HIGH).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Serial Number", style = MaterialTheme.typography.titleMedium)
                OutlinedTextField(
                    value = serialInput[tier] ?: "",
                    onValueChange = { noise.setSerialInput(tier, it) },
                    label = { Text("Serial number") },
                    modifier = Modifier.fillMaxWidth().testTag("serial-input-${tier.key}"),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { noise.readSerial(tier) }, enabled = canRun, modifier = Modifier.testTag("serial-read-${tier.key}")) { Text("Read") }
                    OutlinedButton(onClick = { noise.writeSerial(tier) }, enabled = canRun, modifier = Modifier.testTag("serial-write-${tier.key}")) { Text("Write") }
                }
            }
        }
        // The LED card is switched off for now. The LED commands and their
        // state in the models are kept.
        // Card(Modifier.fillMaxWidth()) {
        //     Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        //         Text("LED 1", style = MaterialTheme.typography.titleMedium)
        //         val on = ledOn[tier]
        //         val label = when (on) {
        //             true -> "LED 1 is on. Tap to switch it off"
        //             false -> "LED 1 is off. Tap to switch it on"
        //             null -> "LED 1 state not read yet. Tap to read it"
        //         }
        //         Row(verticalAlignment = Alignment.CenterVertically) {
        //             Box(
        //                 Modifier
        //                     .size(44.dp)
        //                     .background(
        //                         when (on) {
        //                             true -> Color(0xFFFBC02D)
        //                             false -> Color.Gray
        //                             null -> MaterialTheme.colorScheme.outline
        //                         },
        //                         CircleShape,
        //                     )
        //                     .testTag("led-${tier.key}")
        //                     .clickable(enabled = canRun) { noise.tapLed(tier) },
        //                 contentAlignment = Alignment.Center,
        //             ) {
        //                 if (on == null) Icon(Icons.Filled.Refresh, contentDescription = null, tint = Color.White)
        //             }
        //             Spacer(Modifier.width(12.dp))
        //             Text(label, Modifier.weight(1f).testTag("led-label-${tier.key}"), style = MaterialTheme.typography.bodySmall)
        //             IconButton(onClick = { noise.readLed(tier) }, enabled = canRun, modifier = Modifier.testTag("led-read-${tier.key}")) {
        //                 Icon(Icons.Filled.Refresh, contentDescription = "Read LED state")
        //             }
        //         }
        //     }
        // }
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.privilegeBar(permitted = true).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Echo", style = MaterialTheme.typography.titleMedium)
                OutlinedTextField(
                    value = echoInput[tier] ?: "",
                    onValueChange = { noise.setEchoInput(tier, it) },
                    label = { Text("Payload") },
                    modifier = Modifier.fillMaxWidth().testTag("echo-input-${tier.key}"),
                )
                OutlinedButton(onClick = { noise.echo(tier) }, enabled = canRun, modifier = Modifier.testTag("echo-write-${tier.key}")) { Text("Write") }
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

/** The Tools tab: the firmware update card, and below it the soak loop with its counters. */
@Composable
fun ToolsScreen(loop: LoopViewModel, update: UpdateViewModel, modifier: Modifier = Modifier) {
    val state by loop.state.collectAsState()
    val selected by loop.selected.collectAsState()
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        DeviceHeader(selected)
        UpdateCard(update)
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(if (state.isRunning) "Connection soak test (running)" else "Connection soak test", style = MaterialTheme.typography.titleMedium)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { loop.start() }, enabled = !state.isRunning && selected != null, modifier = Modifier.testTag("loop-start")) { Text("Start") }
                    OutlinedButton(onClick = { loop.stop() }, enabled = state.isRunning, modifier = Modifier.testTag("loop-stop")) { Text("Stop") }
                }
                Text("Each cycle connects, echoes, and disconnects. It uses the high-tier pairing, or the low-tier pairing when that is the only one.", style = MaterialTheme.typography.bodySmall)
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
