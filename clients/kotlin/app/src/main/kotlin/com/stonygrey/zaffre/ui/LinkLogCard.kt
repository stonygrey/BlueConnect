// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Card
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.stonygrey.zaffre.domain.LinkCapture
import kotlinx.coroutines.launch

/**
 * The link log card of a device's page: the switch and the size of
 * [LinkCapture], how much it holds, and the Export and Clear buttons. The log
 * holds the traffic of every device, so the card is the same whichever
 * device is selected.
 */
@Composable
fun LinkLogCard(linkLog: LinkLogViewModel) {
    val state by linkLog.state.collectAsState()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var choosingSize by remember { mutableStateOf(false) }
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Link log", Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                Text(if (state.isEnabled) "On" else "Off", Modifier.padding(end = 8.dp).testTag("link-log-enabled-label"))
                Switch(checked = state.isEnabled, onCheckedChange = { linkLog.setEnabled(it) }, modifier = Modifier.testTag("link-log-enabled"))
            }
            Text(
                "Keeps the most recent traffic of every device, with requests and responses decrypted.",
                style = MaterialTheme.typography.bodySmall,
            )
            Text(state.usageText(), Modifier.testTag("link-log-usage"))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(
                    onClick = { scope.launch { linkLog.export(context.cacheDir)?.let { shareFile(context, it, "text/plain") } } },
                    enabled = state.lines > 0,
                    modifier = Modifier.testTag("link-log-export"),
                ) { Text("Export") }
                TextButton(onClick = { linkLog.clear() }, enabled = state.lines > 0, modifier = Modifier.testTag("link-log-clear")) { Text("Clear") }
                Spacer(Modifier.weight(1f))
                Box {
                    OutlinedButton(onClick = { choosingSize = true }, modifier = Modifier.testTag("link-log-size")) {
                        Text("Size: ${LinkCapture.capacityText(state.capacity)}")
                    }
                    DropdownMenu(expanded = choosingSize, onDismissRequest = { choosingSize = false }) {
                        for (capacity in LinkCapture.CAPACITIES) {
                            DropdownMenuItem(
                                text = { Text(LinkCapture.capacityText(capacity)) },
                                onClick = {
                                    linkLog.setCapacity(capacity)
                                    choosingSize = false
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}
