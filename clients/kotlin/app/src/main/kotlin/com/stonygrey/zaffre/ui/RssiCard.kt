// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.stonygrey.zaffre.domain.RssiColours
import com.stonygrey.zaffre.domain.RssiHistory
import com.stonygrey.zaffre.domain.RssiReading
import com.stonygrey.zaffre.domain.RssiScale

// The eight colours of the coloured lines in the signal strength graph, and
// of their markers in the device list, by the slot of `RssiColours`.
// Neighbouring colours stay distinct under the common colour vision
// deficiencies. The dark values are the same hues at the lightness that the
// dark surface needs.
private val lightSeries = listOf(0xFF257DE0, 0xFFF47230, 0xFF00B894, 0xFFF2A600, 0xFFEE7FAC, 0xFF008A17, 0xFF6A4CE2, 0xFFEC4647).map(::Color)
private val darkSeries = listOf(0xFF338CED, 0xFFE76624, 0xFF00A888, 0xFFD28E05, 0xFFE24D8B, 0xFF0AAC23, 0xFF9887EF, 0xFFEB6263).map(::Color)

/** The colour of each slot of `RssiColours` in the theme the app is showing. */
@Composable
internal fun rssiSeriesColours(): List<Color> = if (isSystemInDarkTheme()) darkSeries else lightSeries

/**
 * The Signal strength card of the device list: one line for each device
 * over the last minute, on a fixed scale from `RssiScale.WEAKEST_DBM` to
 * `RssiScale.STRONGEST_DBM`. Every device is drawn. A room can have twenty
 * devices and there are eight colours that can be told apart, so a line is
 * grey until the user colours it with the [RssiMarker] of its row.
 *
 * The graph prints no device names. The marker in a device's row has the
 * colour of its line, and a name at the end of a line would move with every
 * reading. The graph is not shared.
 */
@Composable
fun RssiCard(history: RssiHistory, colours: RssiColours) {
    Card(Modifier.fillMaxWidth().testTag("rssi-card")) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("Signal strength", style = MaterialTheme.typography.titleMedium)
            RssiGraph(history, colours)
        }
    }
}

/**
 * The graph of [history] at the time of its latest readings. The lines are
 * drawn in order of device id, so they are stacked the same way each time.
 * The grey lines are drawn first and the coloured lines over them, each on
 * a wider line of the card's colour that separates it from the lines it
 * crosses.
 */
@Composable
private fun RssiGraph(history: RssiHistory, colours: RssiColours) {
    val series = rssiSeriesColours()
    val surface = CardDefaults.cardColors().containerColor
    val secondary = MaterialTheme.colorScheme.onSurfaceVariant
    val grid = MaterialTheme.colorScheme.outlineVariant
    val axis = MaterialTheme.colorScheme.outline
    val measurer = rememberTextMeasurer(cacheSize = 16)
    val label = TextStyle(fontSize = 11.sp)
    val devices = history.devices.size

    // Above the plot is 8 dp for the top label, and under it is one row of labels.
    val height = with(LocalDensity.current) { 8.dp + 140.dp + 4.dp + 11.sp.toDp() + 5.dp }
    Canvas(
        Modifier.widthIn(max = 520.dp).fillMaxWidth().height(height).testTag("rssi-chart"),
        contentDescription = "Signal strength of $devices ${if (devices == 1) "device" else "devices"} over the last ${RssiHistory.WINDOW_MILLIS / 1000} seconds",
    ) {
        val em = 11.sp.toPx()

        // The labels of the vertical axis end at gutter, and the plot
        // starts 8 dp after it. The right margin is room for the disc at
        // the end of a coloured line.
        val gutter = measurer.measure("${RssiScale.WEAKEST_DBM}", label).size.width.toFloat()
        val left = gutter + 8.dp.toPx()
        val top = 8.dp.toPx()
        val plotWidth = size.width - left - 8.dp.toPx()
        val plotHeight = 140.dp.toPx()
        val labelBase = top + plotHeight + 4.dp.toPx() + em

        fun print(text: String, x: Float, baseline: Float, align: Float) {
            val layout = measurer.measure(text, label)
            drawText(layout, secondary, Offset(x - layout.size.width * align, baseline - layout.firstBaseline))
        }

        fun point(reading: RssiReading) = Offset(
            left + RssiScale.position(reading.atMillis, history.takenMillis) * plotWidth,
            top + (1 - RssiScale.level(reading.dbm)) * plotHeight,
        )

        for (dbm in RssiScale.WEAKEST_DBM until RssiScale.STRONGEST_DBM step 20) {
            val y = top + (1 - RssiScale.level(dbm)) * plotHeight
            drawLine(if (dbm == RssiScale.WEAKEST_DBM) axis else grid, Offset(left, y), Offset(left + plotWidth, y), 1.dp.toPx())
            print("$dbm", gutter, y + 0.36f * em, align = 1f)
        }
        print("${RssiHistory.WINDOW_MILLIS / 1000} s ago", left, labelBase, align = 0f)
        print("${RssiHistory.WINDOW_MILLIS / 2000} s", left + plotWidth / 2, labelBase, align = 0.5f)
        print("now", left + plotWidth, labelBase, align = 1f)

        val lines = history.devices.toSortedMap()
        for ((id, readings) in lines) {
            if (colours.slotOf(id) == null) trace(readings.map(::point), secondary.copy(alpha = 0.55f), 1.dp.toPx())
        }

        // The disc at the end of a coloured line marks its latest reading.
        // The discs are drawn after every line, so no line covers one.
        val ends = mutableListOf<Pair<Offset, Color>>()
        for ((id, readings) in lines) {
            val colour = series[colours.slotOf(id) ?: continue]
            val points = readings.map(::point)
            trace(points, surface, 5.dp.toPx())
            trace(points, colour, 2.dp.toPx())
            ends += points.last() to colour
        }
        for ((end, colour) in ends) {
            drawCircle(surface, 6.dp.toPx(), end)
            drawCircle(colour, 5.dp.toPx(), end)
        }
    }
}

/** A line through [points], [width] wide. A device with one reading gets a dot as wide as the line. */
private fun DrawScope.trace(points: List<Offset>, colour: Color, width: Float) {
    if (points.size == 1) {
        drawCircle(colour, width / 2, points[0])
        return
    }
    val path = Path()
    points.forEachIndexed { index, point -> if (index == 0) path.moveTo(point.x, point.y) else path.lineTo(point.x, point.y) }
    drawPath(path, colour, style = Stroke(width, cap = StrokeCap.Round, join = StrokeJoin.Round))
}

/**
 * The marker at the start of a device's row in the device list. It gives
 * the device's line in the signal strength graph a colour, and shows that
 * colour: an outlined ring while the line is grey ([colour] is null), and a
 * disc of the line's colour otherwise. The ring is 13 dp across in a tap
 * target of 48 dp. The marker's `toggleable` modifier consumes the tap, so
 * the row's `clickable` modifier does not receive it and the device's page
 * does not open. [title] is the row's title, for the content description.
 */
@Composable
internal fun RssiMarker(title: String, colour: Color?, onToggle: () -> Unit, modifier: Modifier = Modifier) {
    Box(
        modifier
            .size(48.dp)
            .toggleable(value = colour != null, role = Role.Switch, onValueChange = { onToggle() })
            .semantics { contentDescription = "Colour the line of $title" }
            .testTag("rssi-marker"),
        contentAlignment = Alignment.Center,
    ) {
        val ring = Modifier.size(13.dp)
        Box(if (colour != null) ring.background(colour, CircleShape) else ring.border(1.5.dp, MaterialTheme.colorScheme.onSurfaceVariant, CircleShape))
    }
}
