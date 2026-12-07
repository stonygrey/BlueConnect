// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre

import android.Manifest
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.hasAnySibling
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasStateDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.stonygrey.blueconnect.abstractions.ProductConstants
import com.stonygrey.zaffre.ui.MainActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.BeforeClass
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Drives the app against a board over the radio: select the board,
 * register both tiers, run the commands under each tier, list the board's images
 * through MCUmgr, run three soak cycles, unregister, and read from the board's
 * advertisement that it holds no registration. The advertising interval write changes the board's address, so the later
 * steps pass only if the scanner kept the board under one id.
 *
 * It needs the board advertising, the Bluetooth permissions granted, and
 * `lib/device confirm` running in a loop to stand in for the button (see
 * `documents/clients.md`).
 */
@RunWith(AndroidJUnit4::class)
class HardwareFlowTest {
    companion object {
        /**
         * Gradle reinstalls the app for every connected test run, which resets its
         * runtime permissions, and the activity launches before any `@Before`
         * method runs. Granting here, before the rule, keeps the permission
         * dialog from covering the scan page.
         */
        @JvmStatic
        @BeforeClass
        fun grantBluetoothPermissions() {
            val instrumentation = InstrumentationRegistry.getInstrumentation()
            val target = instrumentation.targetContext.packageName
            for (permission in listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)) {
                instrumentation.uiAutomation.grantRuntimePermission(target, permission)
            }
        }
    }

    @get:Rule
    val rule = createAndroidComposeRule<MainActivity>()

    @Test
    fun registerCommandsLoopAndUnregister() {
        // Other boards may be in range, so the board under test is the row
        // marked as registered with this app, or else the row that advertises a
        // serial number.
        waitForTag("page-title", 60_000)
        openDevices()
        val registeredRow = hasTestTag("device-row") and hasContentDescription("registered: ", substring = true)
        if (runCatching { rule.waitUntil(15_000) { nodes(registeredRow).isNotEmpty() } }.isSuccess) {
            rule.onAllNodes(registeredRow).onFirst().performClick()
            // Selecting a row opens the device's page. The tiers the app holds
            // from earlier use are unregistered on its Security page. The board then advertises its
            // serial number from a new address, and the scanner lists it
            // under the platform's id.
            openSection("section-security")
            for (tier in listOf("high", "low")) {
                if (nodes(hasTestTag("unregister-$tier")).isNotEmpty()) {
                    waitEnabled("unregister-$tier")
                    rule.onNodeWithTag("unregister-$tier").performClick()
                    waitForText("status-$tier", "Not registered", 45_000)
                }
            }
            openDevices()
        }
        val namedRow = hasTestTag("device-row") and textMatches(Regex("^${Regex.escape(ProductConstants.DEVICE_NAME)}: ([^:]+: )?[0-9]+$"))
        rule.waitUntil(60_000) { nodes(namedRow).isNotEmpty() }
        // The chevron button expands the row's advertisement summary and
        // leaves the device list open. The row body then selects the device.
        rule.onAllNodes(hasTestTag("adv-toggle") and hasAnySibling(namedRow)).onFirst().performClick()
        rule.waitUntil(5_000) { nodes(hasTestTag("adv-summary")).isNotEmpty() }
        assertTrue(nodes(hasTestTag("back")).isEmpty())
        rule.onAllNodes(namedRow).onFirst().performClick()

        // Register High, then Low; the confirm comes over USB from the watcher.
        openSection("section-security")
        for (tier in listOf("high", "low")) {
            waitEnabled("register-$tier")
            rule.onNodeWithTag("register-$tier").performClick()
            waitForText("status-$tier", "Sessions are encrypted", 45_000)
        }

        // High: the temperature, and the advertising interval read and
        // written. Write sends the interval that Read returned, so the board
        // keeps its interval.
        openSection("section-commands")
        rule.onNodeWithTag("tier-high").performClick()
        clickAndExpectToast("temperature-read-high", "Temperature")
        clickAndExpectToast("interval-read-high", "Advertising interval")
        clickAndExpectToast("interval-write-high", "Advertising interval is now")

        // Low: the temperature is read, and the device refuses to read the
        // advertising interval.
        rule.onNodeWithTag("tier-low").performClick()
        clickAndExpectToast("temperature-read-low", "Temperature")
        clickAndExpectToast("interval-read-low", "STATUS_PERMISSION_DENIED")

        // MCUmgr: the image list comes back as a table, on a high privilege
        // session.
        openSection("section-mcumgr")
        waitForTag("command-image-list", 60_000)
        rule.onNodeWithTag("command-image-list").performScrollTo().performClick()
        waitEnabled("run")
        rule.onNodeWithTag("run").performClick()
        waitForTag("table", 60_000)

        // Soak test: three cycles with no failures.
        openSection("section-soak")
        waitEnabled("loop-start")
        rule.onNodeWithTag("loop-start").performClick()
        rule.waitUntil(180_000) { (textOf("loop-tests").toIntOrNull() ?: 0) >= 3 }
        rule.onNodeWithTag("loop-stop").performClick()
        rule.waitUntil(60_000) { runCatching { rule.onNodeWithTag("loop-start").assertIsEnabled() }.isSuccess }
        assertEquals("0", textOf("loop-connection-failures"))
        assertEquals("0", textOf("loop-command-failures"))

        // Unregister both tiers. The snackbar host shows one toast at a time, so
        // a warning queued behind an earlier toast appears up to its 4 s
        // later, and the check waits 5 s for it.
        openSection("section-security")
        val notReached = hasText("Device not reached", substring = true)
        for (tier in listOf("high", "low")) {
            waitEnabled("unregister-$tier")
            rule.onNodeWithTag("unregister-$tier").performClick()
            waitForText("status-$tier", "Not registered", 45_000)
            val warned = runCatching { rule.waitUntil(5_000) { nodes(notReached).isNotEmpty() } }.isSuccess
            val toast = nodes(notReached).firstOrNull()?.config?.getOrNull(SemanticsProperties.Text)?.joinToString("") { it.text }
            assertFalse("$tier unregister did not reach the board: ${toast ?: ""}", warned)
        }

        // The app clears its record even when the board is not reached, so
        // the statuses do not show that the board cleared its slots. The
        // board's advertisement does: its row's Slots pinned value is None.
        // The row stays expanded from the start of the test while the board
        // keeps its id, so the chevron is pressed only when it is collapsed.
        openDevices()
        assertTrue(
            "the board did not advertise its serial number after unregister",
            runCatching { rule.waitUntil(60_000) { nodes(namedRow).isNotEmpty() } }.isSuccess,
        )
        val toggle = hasTestTag("adv-toggle") and hasAnySibling(namedRow)
        if (nodes(toggle and hasStateDescription("Collapsed")).isNotEmpty()) {
            rule.onAllNodes(toggle).onFirst().performClick()
        }
        assertTrue(
            "Slots pinned was '${slotsPinned(namedRow) ?: ""}' after unregister",
            runCatching { rule.waitUntil(30_000) { slotsPinned(namedRow) == "None" } }.isSuccess,
        )
    }

    /**
     * The Slots pinned value in the expanded summary of the first row that
     * matches [row], or null when that row is not expanded. Any number of
     * rows can be expanded, so a summary belongs to the device row in its
     * nearest ancestor that has one. A summary's texts are its labels, each
     * followed by its value.
     */
    private fun slotsPinned(row: SemanticsMatcher): String? {
        val isRow = hasTestTag("device-row")
        for (summary in nodes(hasTestTag("adv-summary"))) {
            var ancestor = summary.parent
            var rows = emptyList<SemanticsNode>()
            while (ancestor != null && rows.isEmpty()) {
                rows = descendants(ancestor).filter(isRow::matches)
                ancestor = ancestor.parent
            }
            if (rows.none(row::matches)) continue
            val texts = descendants(summary).flatMap { node ->
                node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }
            }
            val label = texts.indexOf("Slots pinned")
            return if (label < 0) null else texts.getOrNull(label + 1)
        }
        return null
    }

    /** The nodes under [node], each before its own children. */
    private fun descendants(node: SemanticsNode): List<SemanticsNode> =
        node.children.flatMap { listOf(it) + descendants(it) }

    /** `fetchSemanticsNodes` throws while the first frame is not yet composed; before then nothing is found. */
    private fun nodes(matcher: androidx.compose.ui.test.SemanticsMatcher) =
        runCatching { rule.onAllNodes(matcher).fetchSemanticsNodes() }.getOrDefault(emptyList())

    /** Matches a node with a text that contains a match of [pattern]. */
    private fun textMatches(pattern: Regex) =
        androidx.compose.ui.test.SemanticsMatcher("text matches $pattern") { node ->
            node.config.getOrNull(SemanticsProperties.Text)?.any { pattern.containsMatchIn(it.text) } == true
        }

    /** Closes pages until the device list is shown. */
    private fun openDevices() {
        while (nodes(hasTestTag("back")).isNotEmpty()) {
            rule.onNodeWithTag("back").performClick()
            rule.waitForIdle()
        }
    }

    /** Closes pages until the device's page is shown, then opens the section with [tag]. */
    private fun openSection(tag: String) {
        while (nodes(hasTestTag(tag)).isEmpty() && nodes(hasTestTag("back")).isNotEmpty()) {
            rule.onNodeWithTag("back").performClick()
            rule.waitForIdle()
        }
        rule.onNodeWithTag(tag).performClick()
    }

    private fun waitForTag(tag: String, timeoutMillis: Long) {
        rule.waitUntil(timeoutMillis) { nodes(hasTestTag(tag)).isNotEmpty() }
    }

    private fun waitEnabled(tag: String, timeoutMillis: Long = 60_000) {
        rule.waitUntil(timeoutMillis) { runCatching { rule.onNodeWithTag(tag).assertIsEnabled() }.isSuccess }
    }

    private fun waitForText(tag: String, text: String, timeoutMillis: Long) {
        rule.waitUntil(timeoutMillis) { nodes(hasTestTag(tag) and hasText(text, substring = true)).isNotEmpty() }
    }

    private fun clickAndExpectToast(tag: String, text: String) {
        waitEnabled(tag)
        rule.onNodeWithTag(tag).performClick()
        rule.waitUntil(45_000) { nodes(hasText(text, substring = true)).isNotEmpty() }
    }

    private fun textOf(tag: String): String {
        val node = nodes(hasTestTag(tag)).firstOrNull() ?: return ""
        val texts = node.config.getOrNull(SemanticsProperties.Text) ?: return ""
        return texts.joinToString("") { it.text }
    }
}

