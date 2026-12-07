// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import android.content.Context
import android.graphics.Bitmap
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.inset
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.createFontFamilyResolver
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.stonygrey.zaffre.domain.LoopState
import com.stonygrey.zaffre.domain.SoakAxis
import com.stonygrey.zaffre.domain.SoakChart
import com.stonygrey.zaffre.domain.SoakColumn
import com.stonygrey.zaffre.domain.SoakHistogram
import com.stonygrey.zaffre.domain.SoakSample
import com.stonygrey.zaffre.domain.SoakView
import java.io.ByteArrayOutputStream
import java.time.Instant
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * How many points the graph of the Soak test page has at most. On a phone
 * 412 dp wide the plot is about 288 dp wide, so the points are 2 dp apart.
 */
internal const val SOAK_PAGE_COLUMNS = 136

/** How many points the graph of the shared image has at most, on a plot about 600 dp wide. */
internal const val SOAK_IMAGE_COLUMNS = 300

/** The colours of a soak graph. */
internal data class SoakPalette(
    val surface: Color,
    val ink: Color,
    val secondaryInk: Color,
    val grid: Color,
    val axis: Color,
    val strip: Color,
    val line: Color,
    val connectionFailed: Color,
    val commandFailed: Color,
) {
    companion object {
        /**
         * Fixed colours on white for the shared image, which is opened
         * outside the app and has no theme. The line is the primary colour
         * of the app's light colour scheme.
         */
        val Image = SoakPalette(
            surface = Color(0xFFFFFFFF),
            ink = Color(0xFF212121),
            secondaryInk = Color(0xFF616161),
            grid = Color(0xFFE0E0E0),
            axis = Color(0xFF9E9E9E),
            strip = Color(0xFFF5F5F5),
            line = lightColorScheme().primary,
            connectionFailed = Color(0xFFC62828),
            commandFailed = Color(0xFFE65100),
        )
    }
}

/**
 * One of the two soak graphs, drawn with a `DrawScope`. `SoakChartCard`
 * draws it in a `Canvas`, and [soakImage] draws it into a bitmap, so the
 * page and the shared image have the same drawing.
 *
 * The plot, the strip, and the markers have fixed sizes in dp. The text is
 * 11 sp, and each distance that has to fit text is worked out from the size
 * of that text, because the phone's font scale changes it. The graph is as
 * wide as the `DrawScope`, and it is [height] high.
 */
internal class SoakDrawing(
    samples: List<SoakSample>,
    private val view: SoakView,
    private val limit: Int,
    private val palette: SoakPalette,
    private val measurer: TextMeasurer,
    private val density: Density,
) {
    private enum class Anchor { START, MIDDLE, END }

    private val cycles = samples.size
    private val columns: List<SoakColumn> = if (view == SoakView.OVER_THE_RUN) SoakChart.columns(samples, limit) else emptyList()
    private val histogram: SoakHistogram = if (view == SoakView.DISTRIBUTION) SoakChart.histogram(samples) else SoakHistogram(0, 0, emptyList())

    private val label = TextStyle(fontSize = 11.sp)
    private val strong = label.copy(fontWeight = FontWeight.Medium)

    /** The font size in pixels. */
    private val em = with(density) { 11.sp.toPx() }

    /** How far the baseline of a label is under the line that the label is centred on. */
    private val drop = 0.36f * em

    private val plotHeight = 140.dp.px

    /**
     * The least height between the tallest bar of the distribution and the
     * top gridline. The count of that bar is printed there, with its
     * baseline 4 dp above the bar, on a rectangle that is from 1 dp above
     * the bar to one font size above the baseline.
     */
    private val countRoom = em + 7.dp.px

    /** The time axis of the graph over the run, in milliseconds, or the count axis of the distribution. */
    private val axis: SoakAxis =
        if (view == SoakView.OVER_THE_RUN) SoakChart.axis(columns.maxOfOrNull { it.connectMs ?: 0.0 } ?: 0.0, smallest = 10)
        else SoakChart.countAxis(histogram.counts.maxOrNull() ?: 0, plotHeight, countRoom)

    // The layout, in pixels from the top left corner. The labels of the
    // vertical axis end at gutter, and the plot starts at left. The gutter is
    // as wide as "10,000" or wider, so the plot does not move while the axis
    // grows to that value. The right margin is half the width of "100,000",
    // which the distribution prints centred on the plot's right edge.
    private val gutter = listOf("10,000", "Failed", SoakChart.number(axis.top)).maxOf { widthOf(it) }
    private val left = gutter + 8.dp.px
    private val right = widthOf("100,000") / 2 + 2.dp.px
    private val plotTop = 16.dp.px
    private val plotBottom = plotTop + plotHeight
    private val stripTop = plotBottom + 5.dp.px
    private val stripHeight = 20.dp.px
    private val labelBase = stripTop + stripHeight + 4.dp.px + em
    private val legendMiddle = labelBase + 7.dp.px + em

    /** The height of the graph in pixels. Both views have it, so the card changes height only by the note under the distribution. */
    val height: Float = legendMiddle + 12.dp.px

    private val Dp.px: Float get() = with(density) { toPx() }

    private fun widthOf(text: String, style: TextStyle = label): Float = measurer.measure(text, style).size.width.toFloat()

    /**
     * The column under a tap at [position] on a graph [width] wide, or null
     * when the tap is outside the plot or the graph has no columns. Each
     * column has an equal share of the plot's width.
     */
    fun columnAt(position: Offset, width: Float): Int? {
        val plotWidth = width - left - right
        if (columns.isEmpty() || plotWidth <= 0) return null
        if (position.x < left || position.x >= left + plotWidth || position.y < plotTop || position.y > plotBottom) return null
        return min(((position.x - left) / plotWidth * columns.size).toInt(), columns.lastIndex)
    }

    /**
     * Draws the graph. [selected] is the column the user tapped. The graph
     * over the run marks it and prints its cycle, time, and outcome beside
     * it.
     */
    fun DrawScope.draw(selected: Int?) {
        val plotWidth = size.width - left - right
        if (plotWidth <= 0) return
        verticalAxis(plotWidth)
        if (view == SoakView.DISTRIBUTION) distribution(plotWidth) else overTheRun(plotWidth, selected)
    }

    private fun DrawScope.overTheRun(plotWidth: Float, selected: Int?) {
        val secondary = palette.secondaryInk
        drawRoundRect(palette.strip, Offset(left, stripTop), Size(plotWidth, stripHeight), CornerRadius(4.dp.px))
        print("Failed", gutter, stripTop + stripHeight / 2 + drop, Anchor.END, secondary)
        print("Cycle", gutter, labelBase, Anchor.END, secondary)
        cycleLabels(plotWidth)

        fun x(column: Int) = left + (column + 0.5f) * plotWidth / columns.size
        fun y(milliseconds: Double) = plotBottom - (milliseconds / axis.top).toFloat() * plotHeight

        val marked = selected?.takeIf { it in columns.indices }
        if (marked != null) drawLine(secondary, Offset(x(marked), plotTop), Offset(x(marked), plotBottom), 1.dp.px)

        // One sub-path for each unbroken run of columns that have a connect
        // time. A column with no such neighbour is drawn as a dot as wide
        // as the line.
        val path = Path()
        var penDown = false
        columns.forEachIndexed { index, column ->
            val time = column.connectMs
            if (time == null) {
                penDown = false
                return@forEachIndexed
            }
            val alone = !penDown && columns.getOrNull(index + 1)?.connectMs == null
            when {
                alone -> drawCircle(palette.line, 1.dp.px, Offset(x(index), y(time)))
                penDown -> path.lineTo(x(index), y(time))
                else -> path.moveTo(x(index), y(time))
            }
            penDown = !alone
        }
        drawPath(path, palette.line, style = Stroke(2.dp.px, cap = StrokeCap.Round, join = StrokeJoin.Round))

        // The markers of neighbouring columns overlap in a run of more than
        // about 22 cycles, so each has an outline in the strip's colour that
        // separates it from the one under it.
        columns.forEachIndexed { index, column ->
            val middle = Offset(x(index), stripTop + stripHeight / 2)
            if (column.connectionFailures > 0) connectionMarker(middle, palette.strip)
            if (column.commandFailures > 0) commandMarker(middle, palette.strip)
        }

        if (marked != null) {
            val column = columns[marked]
            val pointY = column.connectMs?.let { y(it) }
            if (pointY != null) {
                drawCircle(palette.surface, 6.dp.px, Offset(x(marked), pointY))
                drawCircle(palette.line, 5.dp.px, Offset(x(marked), pointY))
            }
            callout(x(marked), pointY, column, plotWidth)
        }

        val connectionText = "Connection failed"
        connectionMarker(Offset(left + 7.dp.px, legendMiddle), palette.surface)
        print(connectionText, left + 19.dp.px, legendMiddle + drop, Anchor.START, secondary)
        val second = left + 19.dp.px + widthOf(connectionText) + 19.dp.px
        commandMarker(Offset(second, legendMiddle), palette.surface)
        print("Command failed", second + 12.dp.px, legendMiddle + drop, Anchor.START, secondary)
    }

    private fun DrawScope.distribution(plotWidth: Float) {
        // This view has no strip of failures, so the labels of the
        // horizontal axis are directly under the baseline.
        val edgeBase = plotBottom + 4.dp.px + em
        val bands = histogram.counts.size

        // The label of the first band edge is centred on the plot's left
        // edge, so a label as wide as "1,000" reaches into the gutter. The
        // unit ends 4 dp before it.
        val firstEdge = if (bands == 0) 0f else widthOf(SoakChart.number(histogram.lowerBound))
        print("ms", min(gutter, left - firstEdge / 2 - 4.dp.px), edgeBase, Anchor.END, palette.secondaryInk)
        if (bands == 0) return

        val band = plotWidth / bands
        val bar = (band - 4.dp.px).coerceIn(2.dp.px, 24.dp.px)
        val tallest = histogram.counts.max()
        var labelled = false
        histogram.counts.forEachIndexed { index, count ->
            if (count == 0) return@forEachIndexed
            // A bar of one cycle on a tall axis would be under a dp high, so a bar is 2 dp or more.
            val barHeight = max(2.dp.px, count / axis.top.toFloat() * plotHeight)
            val barLeft = left + index * band + (band - bar) / 2
            val barTop = plotBottom - barHeight
            val corner = min(4.dp.px, min(barHeight, bar / 2))
            val outline = Path().apply {
                moveTo(barLeft, plotBottom)
                lineTo(barLeft, barTop + corner)
                quadraticTo(barLeft, barTop, barLeft + corner, barTop)
                lineTo(barLeft + bar - corner, barTop)
                quadraticTo(barLeft + bar, barTop, barLeft + bar, barTop + corner)
                lineTo(barLeft + bar, plotBottom)
                close()
            }
            drawPath(outline, palette.line)

            // The count is printed on the tallest bar only. The axis gives the others.
            if (count == tallest && !labelled) {
                labelled = true
                barCount(SoakChart.number(count), barLeft + bar / 2, barTop, plotWidth)
            }
        }

        val every = (bands + 3) / 4
        for (edge in 0..bands step every) {
            val value = histogram.lowerBound + edge * histogram.bandWidth
            print(SoakChart.number(value), left + edge * band, edgeBase, Anchor.MIDDLE, palette.secondaryInk)
        }
    }

    /**
     * The count of the tallest bar, above that bar, whose middle is at [x]
     * and whose top is at [barTop]. `SoakChart.countMiddle` keeps it inside
     * the plot. A gridline between the bar and the top of the plot can be at
     * the height of the count. The rectangle in the surface colour behind
     * the count covers that part of the line.
     */
    private fun DrawScope.barCount(text: String, x: Float, barTop: Float, plotWidth: Float) {
        val width = widthOf(text, strong) + 4.dp.px
        val middle = SoakChart.countMiddle(x, width, left, left + plotWidth)
        val baseline = barTop - 4.dp.px
        drawRect(palette.surface, Offset(middle - width / 2, baseline - em), Size(width, em + 3.dp.px))
        print(text, middle, baseline, Anchor.MIDDLE, palette.ink, strong)
    }

    /** The baseline, the gridlines of [axis] above it, and their values at the left. */
    private fun DrawScope.verticalAxis(plotWidth: Float) {
        for (tick in 0..axis.divisions) {
            val y = plotBottom - tick * plotHeight / axis.divisions
            drawLine(if (tick == 0) palette.axis else palette.grid, Offset(left, y), Offset(left + plotWidth, y), 1.dp.px)
            print(SoakChart.number(tick * axis.step), gutter, y + drop, Anchor.END, palette.secondaryInk)
        }
    }

    /**
     * Cycle numbers under the strip: cycle 1, and up to five round numbers
     * after it. Cycle 1 is left out when its label would be closer than 6 dp
     * to the label of the first round number.
     */
    private fun DrawScope.cycleLabels(plotWidth: Float) {
        if (cycles == 0) return

        fun x(cycle: Int) = left + (SoakChart.columnOf(cycle - 1, cycles, limit) + 0.5f) * plotWidth / columns.size

        val step = SoakChart.step(cycles.toDouble(), smallest = 1, divisions = 5)
        val room = (widthOf("1") + widthOf(SoakChart.number(step))) / 2 + 6.dp.px
        if (step > 1 && (step > cycles || x(step) - x(1) >= room)) {
            print("1", x(1), labelBase, Anchor.MIDDLE, palette.secondaryInk)
        }
        for (cycle in step..cycles step step) {
            print(SoakChart.number(cycle), x(cycle), labelBase, Anchor.MIDDLE, palette.secondaryInk)
        }
    }

    /**
     * The box beside the selected column, with the two lines of
     * `SoakChart.callout`. The box is on the side of the column that has
     * more room, and inside the plot. `SoakChart.calloutTop` puts it at the
     * top of the plot, or at the bottom when the column's point, at
     * [pointY], is where the box would be at the top.
     */
    private fun DrawScope.callout(x: Float, pointY: Float?, column: SoakColumn, plotWidth: Float) {
        val (first, second) = SoakChart.callout(column)
        val width = max(widthOf(first), widthOf(second, strong)) + 16.dp.px
        val row = 4.dp.px + em
        val height = 2 * row + 8.dp.px
        val beside = if (x > left + plotWidth / 2) x - 8.dp.px - width else x + 8.dp.px
        val boxLeft = beside.coerceIn(left, max(left, left + plotWidth - width))
        val boxTop = SoakChart.calloutTop(pointY, plotTop, plotBottom, height, gap = 2.dp.px, clearance = 8.dp.px)

        drawRoundRect(palette.surface, Offset(boxLeft, boxTop), Size(width, height), CornerRadius(6.dp.px))
        drawRoundRect(palette.axis, Offset(boxLeft, boxTop), Size(width, height), CornerRadius(6.dp.px), style = Stroke(1.dp.px))
        print(first, boxLeft + 8.dp.px, boxTop + row, Anchor.START, palette.secondaryInk)
        print(second, boxLeft + 8.dp.px, boxTop + 2 * row, Anchor.START, palette.ink, strong)
    }

    /** A disc with a cross, 12 dp across, for a cycle whose connection failed. [outline] is the colour behind it. */
    private fun DrawScope.connectionMarker(middle: Offset, outline: Color) {
        drawCircle(outline, 6.75.dp.px, middle)
        drawCircle(palette.connectionFailed, 6.dp.px, middle)
        val arm = 2.4.dp.px
        drawLine(palette.surface, middle + Offset(-arm, -arm), middle + Offset(arm, arm), 1.6.dp.px, StrokeCap.Round)
        drawLine(palette.surface, middle + Offset(arm, -arm), middle + Offset(-arm, arm), 1.6.dp.px, StrokeCap.Round)
    }

    /** A triangle for a cycle whose command failed. The two markers differ in shape, so they can be told apart without their colours. */
    private fun DrawScope.commandMarker(middle: Offset, outline: Color) {
        val triangle = Path().apply {
            moveTo(middle.x, middle.y - 5.8.dp.px)
            lineTo(middle.x + 6.4.dp.px, middle.y + 5.6.dp.px)
            lineTo(middle.x - 6.4.dp.px, middle.y + 5.6.dp.px)
            close()
        }
        drawPath(triangle, outline, style = Stroke(1.5.dp.px, join = StrokeJoin.Round))
        drawPath(triangle, palette.commandFailed)
    }

    /** Draws [text] with its baseline at [baseline], and its start, middle, or end at [x]. */
    private fun DrawScope.print(text: String, x: Float, baseline: Float, anchor: Anchor, colour: Color, style: TextStyle = label) {
        val layout = measurer.measure(text, style)
        val start = when (anchor) {
            Anchor.START -> x
            Anchor.MIDDLE -> x - layout.size.width / 2f
            Anchor.END -> x - layout.size.width
        }
        drawText(layout, colour, Offset(start, baseline - layout.firstBaseline))
    }
}

/**
 * A PNG image of the run for sharing: the four lines of
 * `SoakChart.imageHeader` above the graph of [view], in the colours of
 * `SoakPalette.Image` on white, with no column selected. The image is 712 dp
 * by about 340 dp at 2 pixels to the dp and a font scale of 1, whatever the
 * phone's display and font settings are. PNG is the format because the
 * drawing is made of `DrawScope` calls, and `CanvasDrawScope` runs them on a
 * bitmap.
 */
internal fun soakImage(context: Context, run: LoopState, view: SoakView): ByteArray {
    val density = Density(density = 2f, fontScale = 1f)
    val measurer = TextMeasurer(createFontFamilyResolver(context), density, LayoutDirection.Ltr)
    val palette = SoakPalette.Image
    val drawing = SoakDrawing(run.samples, view, SOAK_IMAGE_COLUMNS, palette, measurer, density)
    val lines = SoakChart.imageHeader(run.deviceName, Instant.ofEpochMilli(run.startedMillis ?: 0), run.samples, view, SOAK_IMAGE_COLUMNS)

    val margin = with(density) { 20.dp.toPx() }
    val header = with(density) { 92.dp.toPx() }
    val width = with(density) { 712.dp.toPx() }
    val height = header + drawing.height + margin
    val bitmap = ImageBitmap(width.roundToInt(), height.roundToInt())
    CanvasDrawScope().draw(density, LayoutDirection.Ltr, Canvas(bitmap), Size(width, height)) {
        drawRect(palette.surface)
        lines.forEachIndexed { index, line ->
            // The title's baseline is 30 dp down, and the three lines under it are 16 dp apart from 50 dp.
            val title = index == 0
            val layout = measurer.measure(line, if (title) TextStyle(fontSize = 16.sp, fontWeight = FontWeight.Medium) else TextStyle(fontSize = 12.sp))
            val baseline = (if (title) 30.dp else (34 + 16 * index).dp).toPx()
            drawText(layout, if (title) palette.ink else palette.secondaryInk, Offset(margin, baseline - layout.firstBaseline))
        }
        inset(margin, header, margin, margin) {
            with(drawing) { draw(selected = null) }
        }
    }
    val png = ByteArrayOutputStream()
    bitmap.asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, png)
    return png.toByteArray()
}
