// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.core.content.ContextCompat
import androidx.lifecycle.ViewModelProvider
import com.stonygrey.zaffre.container
import com.stonygrey.zaffre.data.Tier
import com.stonygrey.zaffre.domain.Toast
import kotlinx.coroutines.flow.Flow

/** The single activity: the permission request, then the five tabs. */
class MainActivity : ComponentActivity() {
    private val requestPermissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { startScanning() }

    private lateinit var scan: ScanViewModel
    private lateinit var noise: NoiseViewModel
    private lateinit var loop: LoopViewModel
    private lateinit var update: UpdateViewModel

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val factory = ZaffreViewModelFactory(container)
        scan = ViewModelProvider(this, factory)[ScanViewModel::class.java]
        noise = ViewModelProvider(this, factory)[NoiseViewModel::class.java]
        loop = ViewModelProvider(this, factory)[LoopViewModel::class.java]
        update = ViewModelProvider(this, factory)[UpdateViewModel::class.java]
        setContent {
            MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()) {
                ZaffreApp(scan, noise, loop, update, container.toasts.messages)
            }
        }
        val needed = listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
            .filter { ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED }
        if (needed.isEmpty()) startScanning() else requestPermissions.launch(needed.toTypedArray())
    }

    private fun startScanning() = scan.start()
}

/**
 * The five tabs: Devices, Noise, High, Low, and Tools. Every tab opens with no
 * device selected, and its buttons are disabled until one is.
 */
@Composable
fun ZaffreApp(scan: ScanViewModel, noise: NoiseViewModel, loop: LoopViewModel, update: UpdateViewModel, toasts: Flow<Toast>) {
    val tab by scan.tab.collectAsState()
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(toasts) {
        toasts.collect { toast ->
            snackbar.currentSnackbarData?.dismiss()
            snackbar.showSnackbar(toast.text, withDismissAction = true, duration = SnackbarDuration.Short)
        }
    }
    Scaffold(
        snackbarHost = { SnackbarHost(snackbar, modifier = Modifier.testTag("toast")) },
        bottomBar = {
            NavigationBar {
                val icons = mapOf(
                    AppTab.DEVICES to Icons.Filled.Search,
                    AppTab.NOISE to Icons.Filled.Lock,
                    AppTab.HIGH to Icons.Filled.KeyboardArrowUp,
                    AppTab.LOW to Icons.Filled.KeyboardArrowDown,
                    AppTab.TOOLS to Icons.Filled.Build,
                )
                AppTab.entries.forEach { entry ->
                    NavigationBarItem(
                        selected = tab == entry,
                        onClick = { scan.open(entry) },
                        icon = { Icon(icons.getValue(entry), contentDescription = entry.label) },
                        label = { Text(entry.label) },
                        modifier = Modifier.testTag(entry.tag),
                    )
                }
            }
        },
    ) { padding ->
        val content = Modifier.padding(padding)
        when (tab) {
            AppTab.DEVICES -> ScanScreen(scan, content)
            AppTab.NOISE -> NoiseScreen(noise, scan, content)
            AppTab.HIGH -> CommandsScreen(noise, Tier.HIGH, content)
            AppTab.LOW -> CommandsScreen(noise, Tier.LOW, content)
            AppTab.TOOLS -> ToolsScreen(loop, update, content)
        }
    }
}
