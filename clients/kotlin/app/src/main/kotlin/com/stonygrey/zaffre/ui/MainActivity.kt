// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.ui

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.core.content.ContextCompat
import androidx.lifecycle.ViewModelProvider
import com.stonygrey.zaffre.container
import com.stonygrey.zaffre.domain.DeviceModels
import com.stonygrey.zaffre.domain.Toast
import kotlinx.coroutines.flow.Flow

/** The single activity: the permission request, then the app's pages. */
class MainActivity : ComponentActivity() {
    private val requestPermissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { startScanning() }

    private lateinit var scan: ScanViewModel
    private lateinit var noise: NoiseViewModel
    private lateinit var loop: LoopViewModel
    private lateinit var update: UpdateViewModel
    private lateinit var linkLog: LinkLogViewModel
    private lateinit var mcuMgr: McuMgrViewModel

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val factory = ZaffreViewModelFactory(container)
        scan = ViewModelProvider(this, factory)[ScanViewModel::class.java]
        noise = ViewModelProvider(this, factory)[NoiseViewModel::class.java]
        loop = ViewModelProvider(this, factory)[LoopViewModel::class.java]
        update = ViewModelProvider(this, factory)[UpdateViewModel::class.java]
        linkLog = ViewModelProvider(this, factory)[LinkLogViewModel::class.java]
        mcuMgr = ViewModelProvider(this, factory)[McuMgrViewModel::class.java]
        setContent {
            MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()) {
                ZaffreApp(scan, noise, loop, update, linkLog, mcuMgr, container.toasts.messages)
            }
        }
        val needed = listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
            .filter { ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED }
        if (needed.isEmpty()) startScanning() else requestPermissions.launch(needed.toTypedArray())
    }

    private fun startScanning() = scan.start()
}

/**
 * The app bar and the open page. The device list opens a device's page, which
 * lists the device's sections, and each section opens its own page. The app
 * bar's arrow and the system's Back both close the open page.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ZaffreApp(
    scan: ScanViewModel, noise: NoiseViewModel, loop: LoopViewModel, update: UpdateViewModel, linkLog: LinkLogViewModel, mcuMgr: McuMgrViewModel,
    toasts: Flow<Toast>,
) {
    val stack by scan.stack.collectAsState()
    val selected by scan.selected.collectAsState()
    val advertisement by scan.advertisement.collectAsState()
    val screen = stack.last()
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(toasts) {
        toasts.collect { toast ->
            snackbar.currentSnackbarData?.dismiss()
            snackbar.showSnackbar(toast.text, withDismissAction = true, duration = SnackbarDuration.Short)
        }
    }
    BackHandler(enabled = stack.size > 1) { scan.back() }
    Scaffold(
        snackbarHost = { SnackbarHost(snackbar, modifier = Modifier.testTag("toast")) },
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        // The device's page is titled with the device's name.
                        // The pages under it show the name below their title.
                        // The advertisement pages show the title of the device
                        // they show, which need not be the selected device.
                        val name = if (screen == Screen.Advertisement || screen == Screen.AdvertisementRaw) {
                            advertisement?.let { DeviceModels.title(it.localName, it.model, scan.recordedName(it)) }
                        } else {
                            selected?.name
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(if (screen == Screen.Device) name ?: "No device" else screen.title, Modifier.testTag("page-title"))
                            // The same icons as the device list: an arrow for
                            // each tier the app holds a registration in.
                            if (screen == Screen.Device) {
                                val registered = selected?.registered
                                if (registered?.high != null) Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "registered: high", tint = Color(0xFF2E7D32))
                                if (registered?.low != null) Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "registered: low", tint = Color(0xFF2E7D32))
                            }
                        }
                        if (screen != Screen.Devices && screen != Screen.Device && name != null) {
                            Text(name, Modifier.testTag("selected-name"), style = MaterialTheme.typography.labelMedium)
                        }
                    }
                },
                navigationIcon = {
                    if (stack.size > 1) {
                        IconButton(onClick = { scan.back() }, modifier = Modifier.testTag("back")) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                        }
                    }
                },
            )
        },
    ) { padding ->
        val content = Modifier.padding(padding)
        when (screen) {
            Screen.Devices -> ScanScreen(scan, content)
            Screen.Device -> DeviceScreen(scan, linkLog, content)
            Screen.Security -> SecurityScreen(noise, scan, content)
            Screen.Commands -> CommandsScreen(noise, content)
            Screen.Firmware -> FirmwareScreen(update, content)
            Screen.McuMgr -> McuMgrScreen(mcuMgr, scan, content)
            is Screen.McuMgrCommand -> McuMgrCommandScreen(mcuMgr, screen, content)
            Screen.Soak -> SoakScreen(loop, content)
            Screen.Advertisement -> AdvertisementScreen(scan, raw = false, content)
            Screen.AdvertisementRaw -> AdvertisementScreen(scan, raw = true, content)
        }
    }
}
