// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.stonygrey.zaffre.domain.Report

/**
 * The MCUmgr page: the commands, under a heading for each group. A tap on a
 * command opens its page. The device is asked which groups it serves when the
 * page opens, and the groups it does not serve are left out.
 */
@Composable
fun McuMgrScreen(mcuMgr: McuMgrViewModel, scan: ScanViewModel, modifier: Modifier = Modifier) {
    val state by mcuMgr.state.collectAsState()
    val selected by mcuMgr.selected.collectAsState()
    LaunchedEffect(selected?.id) { mcuMgr.readGroups() }
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (selected?.registered?.high == null) {
            Text("MCUmgr needs a high privilege registration with the device.", style = MaterialTheme.typography.bodySmall)
        }
        if (state.isReadingGroups) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                Text("Reading the groups the device serves…", Modifier.padding(start = 12.dp), style = MaterialTheme.typography.bodyMedium)
            }
        }
        for (group in state.groups) {
            Text(group.name, Modifier.testTag("group-${group.name}"), style = MaterialTheme.typography.titleMedium)
            Card(Modifier.fillMaxWidth()) {
                group.commands.forEachIndexed { index, command ->
                    if (index > 0) HorizontalDivider()
                    SectionRow(command.name, command.description, "command-${command.group}-${command.name}") {
                        scan.open(Screen.McuMgrCommand(command.group, command.name))
                    }
                }
            }
        }
    }
}

/**
 * One MCUmgr command: a field for each parameter, the Run button, and what
 * the device returned.
 */
@Composable
fun McuMgrCommandScreen(mcuMgr: McuMgrViewModel, screen: Screen.McuMgrCommand, modifier: Modifier = Modifier) {
    val state by mcuMgr.state.collectAsState()
    val selected by mcuMgr.selected.collectAsState()
    val canRun by mcuMgr.canRun.collectAsState()
    LaunchedEffect(screen) { mcuMgr.open(screen.group, screen.name) }
    val command = state.command?.takeIf { it.group == screen.group && it.name == screen.name } ?: return
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(command.description, style = MaterialTheme.typography.bodyMedium)
        for (parameter in command.parameters) {
            OutlinedTextField(
                value = state.inputs[parameter.name].orEmpty(),
                onValueChange = { mcuMgr.setInput(parameter.name, it) },
                label = { Text(if (parameter.optional) "${parameter.name} (optional)" else parameter.name) },
                supportingText = { Text(parameter.description) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth().testTag("input-${parameter.name}"),
            )
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Button(onClick = { mcuMgr.run() }, enabled = canRun && !state.isRunning, modifier = Modifier.testTag("run")) { Text("Run") }
            if (state.isRunning) CircularProgressIndicator(Modifier.padding(start = 12.dp).size(20.dp), strokeWidth = 2.dp)
        }
        if (selected?.registered?.high == null) {
            Text("MCUmgr needs a high privilege registration with the device.", style = MaterialTheme.typography.bodySmall)
        }
        if (state.status.isNotEmpty()) {
            Text(state.status, Modifier.testTag("status"), fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodyMedium)
        }
        state.report?.let { ReportTable(it) }
    }
}

/**
 * A report's table. The cells are padded to the width of their column in a
 * monospaced font, and the table scrolls sideways when it is wider than the
 * page.
 */
@Composable
private fun ReportTable(report: Report) {
    val columns = report.columns ?: return
    val rows = report.rows.orEmpty()
    val widths = columns.indices.map { column -> maxOf(columns[column].length, rows.maxOfOrNull { it.getOrNull(column)?.length ?: 0 } ?: 0) }
    fun line(cells: List<String>) = cells.mapIndexed { column, cell -> cell.padEnd(widths.getOrElse(column) { cell.length }) }.joinToString("  ").trimEnd()
    Card(Modifier.fillMaxWidth().testTag("table")) {
        Column(Modifier.horizontalScroll(rememberScrollState()).padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(line(columns), fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodySmall, softWrap = false)
            for (row in rows) {
                Text(line(row), fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall, softWrap = false)
            }
        }
    }
}
