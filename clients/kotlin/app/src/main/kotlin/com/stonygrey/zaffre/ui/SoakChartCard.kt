// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import com.stonygrey.zaffre.domain.SoakChart
import com.stonygrey.zaffre.domain.SoakCsv
import com.stonygrey.zaffre.domain.SoakSample
import com.stonygrey.zaffre.domain.SoakView
import kotlinx.coroutines.launch

/**
 * The Connect time card of the Soak test page: a caption that says what is
 * drawn, the Share menu, the switch between the two graphs, and the graph
 * of the run's samples. Before the first cycle of a run has finished it
 * shows a line of text in place of the graph.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SoakChartCard(loop: LoopViewModel) {
    val samples by loop.samples.collectAsState()
    val view by loop.view.collectAsState()
    val selected by loop.selectedColumn.collectAsState()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var sharing by remember { mutableStateOf(false) }
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.Top) {
                Column(Modifier.weight(1f)) {
                    Text("Connect time", style = MaterialTheme.typography.titleMedium)
                    Text(
                        SoakChart.caption(view, samples, SOAK_PAGE_COLUMNS),
                        Modifier.testTag("soak-caption"),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Box {
                    IconButton(onClick = { sharing = true }, enabled = samples.isNotEmpty(), modifier = Modifier.testTag("soak-share")) {
                        Icon(Icons.Filled.Share, contentDescription = "Share")
                    }
                    DropdownMenu(expanded = sharing, onDismissRequest = { sharing = false }) {
                        DropdownMenuItem(
                            text = { Text("Share data (CSV)") },
                            onClick = {
                                sharing = false
                                scope.launch {
                                    loop.export(context.cacheDir, "csv") { run, _ -> SoakCsv.write(run.samples).toByteArray(Charsets.UTF_8) }
                                        ?.let { shareFile(context, it, "text/csv") }
                                }
                            },
                            modifier = Modifier.testTag("soak-share-data"),
                        )
                        DropdownMenuItem(
                            text = { Text("Share image (PNG)") },
                            onClick = {
                                sharing = false
                                scope.launch {
                                    loop.export(context.cacheDir, "png") { run, shown -> soakImage(context.applicationContext, run, shown) }
                                        ?.let { shareFile(context, it, "image/png") }
                                }
                            },
                            modifier = Modifier.testTag("soak-share-image"),
                        )
                    }
                }
            }
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                SegmentedButton(
                    selected = view == SoakView.OVER_THE_RUN,
                    onClick = { loop.show(SoakView.OVER_THE_RUN) },
                    shape = SegmentedButtonDefaults.itemShape(0, 2),
                    modifier = Modifier.testTag("soak-view-run"),
                ) { Text("Duration") }
                SegmentedButton(
                    selected = view == SoakView.DISTRIBUTION,
                    onClick = { loop.show(SoakView.DISTRIBUTION) },
                    shape = SegmentedButtonDefaults.itemShape(1, 2),
                    modifier = Modifier.testTag("soak-view-distribution"),
                ) { Text("Distribution") }
            }
            if (samples.isEmpty()) {
                Text(
                    "No cycle has finished.",
                    Modifier.testTag("soak-empty"),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            } else {
                SoakGraph(samples, view, selected, loop::selectColumn)
                SoakChart.note(view, samples)?.let {
                    Text(it, Modifier.testTag("soak-note"), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

/**
 * The graph of [view], in the colours of the theme. A tap on the plot of
 * the graph over the run calls [onSelect] with the column under it. The
 * graph's content description is the run in one sentence.
 */
@Composable
private fun SoakGraph(samples: List<SoakSample>, view: SoakView, selected: Int?, onSelect: (Int) -> Unit) {
    val palette = soakPagePalette()
    val measurer = rememberTextMeasurer(cacheSize = 32)
    val density = LocalDensity.current
    val drawing = remember(samples, view, palette, measurer, density) { SoakDrawing(samples, view, SOAK_PAGE_COLUMNS, palette, measurer, density) }
    val summary = remember(samples) { SoakChart.summary(samples) }
    Canvas(
        Modifier
            .widthIn(max = 520.dp)
            .fillMaxWidth()
            .height(with(density) { drawing.height.toDp() })
            .testTag("soak-chart")
            .pointerInput(drawing) {
                detectTapGestures { position -> drawing.columnAt(position, size.width.toFloat())?.let(onSelect) }
            },
        contentDescription = summary,
    ) {
        with(drawing) { draw(selected) }
    }
}

/**
 * The colours of the graph on the page, from the theme's colour scheme. The
 * graph is on a card, so its surface is the card's container colour. The
 * strip is that colour with 8% of the text colour over it, as one opaque
 * colour, because the outline of a marker in the strip has to cover the
 * marker under it. The colour scheme has no amber, and its error colour in
 * the dark theme is a pale pink, so the two failure colours are fixed: a red
 * and an amber for each theme.
 */
@Composable
private fun soakPagePalette(): SoakPalette {
    val scheme = MaterialTheme.colorScheme
    val surface = CardDefaults.cardColors().containerColor
    val dark = isSystemInDarkTheme()
    return SoakPalette(
        surface = surface,
        ink = scheme.onSurface,
        secondaryInk = scheme.onSurfaceVariant,
        grid = scheme.outlineVariant,
        axis = scheme.outline,
        strip = scheme.onSurface.copy(alpha = 0.08f).compositeOver(surface),
        line = scheme.primary,
        connectionFailed = if (dark) Color(0xFFEF5350) else Color(0xFFC62828),
        commandFailed = if (dark) Color(0xFFFFA726) else Color(0xFFE65100),
    )
}
