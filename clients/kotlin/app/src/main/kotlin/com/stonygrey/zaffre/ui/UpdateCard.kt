// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp

/**
 * The firmware update card of the Firmware page: the version the device runs, the
 * image file to send, and the update's progress. The device accepts an update
 * only on a high privilege session, so the buttons need a high registration.
 */
@Composable
fun UpdateCard(update: UpdateViewModel) {
    val state by update.state.collectAsState()
    val selected by update.selected.collectAsState()
    val canRun by update.canRun.collectAsState()
    val context = LocalContext.current
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) read(context, uri)?.let { (name, bytes) -> update.choose(name, bytes) }
    }
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Firmware update", style = MaterialTheme.typography.titleMedium)
            Text("Device: ${state.deviceVersion ?: "version not read yet"}", Modifier.testTag("update-device-version"))
            val image = state.image
            Text(
                if (image == null) "Image: none chosen" else "Image: ${image.name}, version ${image.version}, ${image.bytes.size} bytes",
                Modifier.testTag("update-image"),
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { update.readVersion() }, enabled = canRun, modifier = Modifier.testTag("update-read")) { Text("Read version") }
                OutlinedButton(onClick = { picker.launch(arrayOf("*/*")) }, enabled = !state.isRunning, modifier = Modifier.testTag("update-choose")) {
                    Text("Choose image")
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { update.start() }, enabled = canRun && state.image != null, modifier = Modifier.testTag("update-start")) { Text("Update") }
                OutlinedButton(onClick = { update.cancel() }, enabled = state.isRunning, modifier = Modifier.testTag("update-cancel")) { Text("Cancel") }
            }
            state.progress?.let { LinearProgressIndicator(progress = { it }, modifier = Modifier.fillMaxWidth().testTag("update-progress")) }
            if (state.status.isNotEmpty()) Text(state.status, Modifier.testTag("update-status"))
            if (selected?.registered?.high == null) {
                Text("An update needs a high privilege registration with the device.", style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

/** The display name and the bytes of a document the user picked. */
private fun read(context: Context, uri: Uri): Pair<String, ByteArray>? {
    val resolver = context.contentResolver
    val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
        if (cursor.moveToFirst()) cursor.getString(0) else null
    } ?: uri.lastPathSegment ?: "image"
    val bytes = resolver.openInputStream(uri)?.use { it.readBytes() } ?: return null
    return name to bytes
}
