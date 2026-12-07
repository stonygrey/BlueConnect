// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Card
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.zaffre.domain.AdvertisementBreakout
import com.stonygrey.zaffre.domain.ByteRole
import com.stonygrey.zaffre.domain.Field
import com.stonygrey.zaffre.domain.Payload
import com.stonygrey.zaffre.domain.StructureView
import kotlinx.coroutines.launch

private val darkText = Color(0xFF141218)

/** The fill of a byte cell and a legend swatch. Every fill is light, so the cell's text is [darkText] on all but the length and type bytes. */
private fun ByteRole.fill(): Color = when (this) {
    ByteRole.HEADER -> Color(0xFF36343B)
    ByteRole.FLAGS, ByteRole.UUID -> Color(0xFF9EC5FF)
    ByteRole.COMPANY -> Color(0xFFC4B5FD)
    ByteRole.STATUS -> Color(0xFFF2C14E)
    ByteRole.VERSION -> Color(0xFFA8D58A)
    ByteRole.LOW_TOKEN, ByteRole.NAME -> Color(0xFF7FD8C8)
    ByteRole.HIGH_TOKEN -> Color(0xFFF5A3C7)
    ByteRole.OTHER -> Color(0xFFCFD8DC)
    ByteRole.UNUSED -> Color.Transparent
}

private val headerBorder = Color(0xFF79747E)
private val headerText = Color(0xFFCAC4D0)

/**
 * The part of a device list row that its chevron button expands: the
 * advertisement's summary, and the Raw and All fields buttons. Raw is shown
 * only when the platform reported the bytes.
 */
@Composable
internal fun AdvertisementSummary(advertisement: Advertisement, now: Long, onRaw: () -> Unit, onAllFields: () -> Unit) {
    Column {
        HorizontalDivider(Modifier.padding(horizontal = 16.dp))
        FieldList(AdvertisementBreakout.summary(advertisement, now), labelWidth = 104, Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp).testTag("adv-summary"))
        Row(Modifier.fillMaxWidth().padding(start = 4.dp, end = 12.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (AdvertisementBreakout.payloads(advertisement).isNotEmpty()) {
                TextButton(onClick = onRaw, modifier = Modifier.testTag("adv-raw")) { Text("Raw") }
            }
            TextButton(onClick = onAllFields, modifier = Modifier.testTag("adv-all-fields")) { Text("All fields") }
        }
    }
}

/**
 * The advertisement page of the device whose Raw or All fields button was
 * tapped, decoded or as bytes. The
 * segmented control at the top switches between the two, and is shown only
 * when the platform reported the bytes. The page follows the device's latest
 * advertisement at each sample of the device list.
 */
@Composable
fun AdvertisementScreen(scan: ScanViewModel, raw: Boolean, modifier: Modifier = Modifier) {
    val advertisement by scan.advertisement.collectAsState()
    val now by scan.sampledMillis.collectAsState()
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
        val current = advertisement
        if (current == null) {
            Text("The device is not advertising.", style = MaterialTheme.typography.bodyMedium)
            return@Column
        }
        val payloads = AdvertisementBreakout.payloads(current)
        if (payloads.isNotEmpty()) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                listOf(false, true).forEachIndexed { index, entry ->
                    SegmentedButton(
                        selected = raw == entry,
                        onClick = { if (raw != entry) scan.openAdvertisement(entry) },
                        shape = SegmentedButtonDefaults.itemShape(index, 2),
                        modifier = Modifier.testTag(if (entry) "adv-view-raw" else "adv-view-decoded"),
                    ) { Text(if (entry) "Raw" else "Decoded") }
                }
            }
        }
        if (raw) RawContent(scan, payloads) else DecodedContent(current, now, payloads)
    }
}

@Composable
private fun DecodedContent(advertisement: Advertisement, now: Long, payloads: List<Payload>) {
    Section("Reception") { FieldList(AdvertisementBreakout.reception(advertisement, now), labelWidth = 128, Modifier.padding(16.dp).testTag("adv-reception")) }
    Section("Identity") { FieldList(AdvertisementBreakout.identity(advertisement, now), labelWidth = 128, Modifier.padding(16.dp).testTag("adv-identity")) }
    for (payload in payloads) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            SectionHeader(payload.title, payload.size)
            for (structure in payload.structures) StructureCard(structure)
        }
    }
}

@Composable
private fun Section(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionHeader(title, null)
        Card(Modifier.fillMaxWidth()) { content() }
    }
}

@Composable
private fun SectionHeader(title: String, right: String?) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.Bottom) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
        right?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}

/** A list of label and value rows, the labels in a column [labelWidth] dp wide. */
@Composable
private fun FieldList(fields: List<Field>, labelWidth: Int, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(9.dp)) {
        for (field in fields) {
            Row {
                Text(field.label, Modifier.width(labelWidth.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(field.value, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, fontFamily = if (field.monospace) FontFamily.Monospace else null)
            }
        }
    }
}

/** One AD structure: its title, its type and offsets, and the body of its type. */
@Composable
private fun StructureCard(structure: StructureView) {
    Card(Modifier.fillMaxWidth().testTag("adv-structure")) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.Bottom) {
                Text(structure.title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                Mono(structure.position, 12, MaterialTheme.colorScheme.onSurfaceVariant)
            }
            when (structure) {
                is StructureView.Flags -> {
                    Mono(structure.value, 15)
                    structure.bits.forEach { Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                }
                is StructureView.Uuids -> structure.uuids.forEach { Mono(it, 13) }
                is StructureView.Text -> Text(structure.text, style = MaterialTheme.typography.bodyLarge)
                is StructureView.Manufacturer -> ManufacturerBody(structure)
            }
        }
    }
}

@Composable
private fun ManufacturerBody(view: StructureView.Manufacturer) {
    Part("Company id", view.companyRange) { Text(view.companyId, style = MaterialTheme.typography.bodyMedium) }
    view.other?.let { Part("Data", null) { Mono(it, 13) } }
    val status = view.status
    if (status != null) {
        Part("Status  0x%02X".format(status), view.statusRange) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                for (bit in 7 downTo 0) {
                    val role = when (bit) {
                        in 5..7 -> ByteRole.STATUS
                        in 2..4 -> ByteRole.HEADER
                        else -> ByteRole.LOW_TOKEN
                    }
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("$bit", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Box(Modifier.fillMaxWidth().height(34.dp)) { ByteCell(role, "${(status shr bit) and 1}") }
                    }
                }
            }
            FieldList(view.statusBits, labelWidth = 76, Modifier.padding(top = 8.dp))
        }
    }
    view.version?.let { Part("Format version", view.versionRange) { Text(it, style = MaterialTheme.typography.bodyMedium) } }
    for (token in view.tokens) {
        Part(token.title, token.range) {
            for ((label, bytes) in listOf("Nonce" to token.nonce, "Tag" to token.tag)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(label, Modifier.width(56.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Mono(bytes, 14)
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.testTag("adv-token-result")) {
                if (token.matches) Icon(Icons.Filled.Check, contentDescription = null, Modifier.size(16.dp).padding(end = 2.dp), tint = Color(0xFF4CAF50))
                Text(token.result, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

/** A part of the manufacturer data: a label, its offsets on the right, and its content. */
@Composable
private fun Part(label: String, range: String?, content: @Composable () -> Unit) {
    Column(Modifier.padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row {
            Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            range?.let { Mono(it, 12, MaterialTheme.colorScheme.onSurfaceVariant) }
        }
        content()
    }
}

@Composable
private fun Mono(text: String, size: Int, color: Color = Color.Unspecified, weight: FontWeight? = null) {
    Text(text, fontFamily = FontFamily.Monospace, fontSize = size.sp, color = color, fontWeight = weight)
}

/** The byte grids of the payloads, and the Copy as hex and Share buttons. */
@Composable
private fun RawContent(scan: ScanViewModel, payloads: List<Payload>) {
    for (payload in payloads) {
        Card(Modifier.fillMaxWidth().testTag("adv-grid")) {
            Column(Modifier.padding(start = 12.dp, end = 12.dp, top = 14.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.padding(horizontal = 4.dp), verticalAlignment = Alignment.Bottom) {
                    Text(payload.title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                    Text(payload.size, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                ByteGrid(payload)
                Legend(payload)
            }
        }
    }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val text = AdvertisementBreakout.hex(payloads)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedButton(
            onClick = { context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("Advertisement", text)) },
            modifier = Modifier.testTag("adv-copy"),
        ) { Text("Copy as hex") }
        OutlinedButton(
            onClick = { scope.launch { scan.exportAdvertisement(context.cacheDir, text)?.let { shareFile(context, it, "text/plain") } } },
            modifier = Modifier.testTag("adv-share"),
        ) { Text("Share") }
    }
}

/** Eight cells to a row, each row led by the offset of its first byte. */
@Composable
private fun ByteGrid(payload: Payload) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        for (rowStart in 0 until payload.cells step 8) {
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("$rowStart", Modifier.width(26.dp).padding(end = 2.dp), fontFamily = FontFamily.Monospace, fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.End)
                for (i in rowStart until rowStart + 8) {
                    Box(Modifier.weight(1f).height(34.dp)) {
                        if (i < payload.cells) ByteCell(payload.roles[i], if (i < payload.bytes.size) "%02X".format(payload.bytes[i]) else "")
                    }
                }
            }
        }
    }
}

/** One byte cell, or a legend swatch with [corner] 3 dp. */
@Composable
private fun ByteCell(role: ByteRole, hex: String, corner: Dp = 6.dp) {
    val shape = RoundedCornerShape(corner)
    val cell = Modifier.fillMaxSize()
    val styled = when (role) {
        ByteRole.UNUSED -> cell.drawBehind {
            drawRoundRect(
                headerBorder, cornerRadius = CornerRadius(corner.toPx()),
                style = Stroke(width = 1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx()))),
            )
        }
        ByteRole.HEADER -> cell.background(role.fill(), shape).border(BorderStroke(1.dp, headerBorder), shape)
        else -> cell.background(role.fill(), shape)
    }
    Box(styled, contentAlignment = Alignment.Center) {
        Mono(hex, 14, if (role == ByteRole.HEADER) headerText else darkText, FontWeight.Medium)
    }
}

@Composable
private fun Legend(payload: Payload) {
    Column(Modifier.padding(start = 4.dp, end = 4.dp, top = 4.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
        for (entry in payload.legend) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(14.dp)) { ByteCell(entry.role, "", corner = 3.dp) }
                Text(entry.offsets, Modifier.padding(start = 8.dp).width(72.dp), fontFamily = FontFamily.Monospace, fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(entry.label, style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}
