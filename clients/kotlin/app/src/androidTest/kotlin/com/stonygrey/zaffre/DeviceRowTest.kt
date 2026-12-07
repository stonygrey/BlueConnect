// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre

import androidx.compose.foundation.layout.Column
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.ProductConstants
import com.stonygrey.blueconnect.abstractions.Rssi
import com.stonygrey.zaffre.ui.AdvertisementSummary
import com.stonygrey.zaffre.ui.DeviceRow
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Checks that [DeviceRow] keeps selection and expansion apart: a tap on the
 * row body selects the device and does not expand the row, a tap on the
 * chevron button expands the row and does not select the device, and two rows
 * can be expanded at once. It needs a device or an emulator but no board.
 */
@RunWith(AndroidJUnit4::class)
class DeviceRowTest {
    @get:Rule
    val rule = createComposeRule()

    private val devices = listOf("A1", "B2").map { id ->
        Advertisement(id, id, "${ProductConstants.DEVICE_NAME}", isConnectable = true, isSecured = false, identityTokens = ByteArray(0), rssi = Rssi(-60, -60, -60), timestampMillis = 0)
    }

    private var selected by mutableStateOf<String?>(null)
    private var expanded by mutableStateOf(emptySet<String>())

    private fun setContent() = rule.setContent {
        MaterialTheme {
            Column {
                for (device in devices) {
                    DeviceRow(
                        device, null, registeredLow = false, registeredHigh = false,
                        isSelected = device.id == selected, isExpanded = device.id in expanded, lineColour = null,
                        onToggleColour = {},
                        onToggleExpanded = { expanded = if (device.id in expanded) expanded - device.id else expanded + device.id },
                        onSelect = { selected = device.id },
                    ) { AdvertisementSummary(device, 0, onRaw = {}, onAllFields = {}) }
                }
            }
        }
    }

    private fun summaries() = rule.onAllNodesWithTag("adv-summary").fetchSemanticsNodes().size

    private fun state(text: String) = SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, text)

    @Test
    fun bodySelectsWithoutExpanding() {
        setContent()
        rule.onAllNodesWithTag("device-row")[0].performClick()
        rule.waitForIdle()
        assertEquals("A1", selected)
        assertEquals(emptySet<String>(), expanded)
        assertEquals(0, summaries())
        rule.onAllNodesWithTag("adv-toggle")[0].assert(state("Collapsed")).assert(hasContentDescription("Show advertisement"))
    }

    @Test
    fun chevronExpandsWithoutSelecting() {
        setContent()
        rule.onAllNodesWithTag("adv-toggle")[1].performClick()
        rule.waitForIdle()
        assertEquals(null, selected)
        assertEquals(setOf("B2"), expanded)
        assertEquals(1, summaries())
        rule.onAllNodesWithTag("adv-toggle")[1].assert(state("Expanded"))

        rule.onAllNodesWithTag("adv-toggle")[1].performClick()
        rule.waitForIdle()
        assertEquals(emptySet<String>(), expanded)
        assertEquals(0, summaries())
    }

    @Test
    fun twoRowsExpandAtOnce() {
        setContent()
        rule.onAllNodesWithTag("adv-toggle")[0].performClick()
        rule.onAllNodesWithTag("adv-toggle")[1].performClick()
        rule.onAllNodesWithTag("device-row")[1].performClick()
        rule.waitForIdle()
        assertEquals(setOf("A1", "B2"), expanded)
        assertEquals("B2", selected)
        assertEquals(2, summaries())
    }
}
