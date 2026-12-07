// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect_native

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import com.stonygrey.blueconnect.abstractions.AddressType
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.BleTimeoutException
import com.stonygrey.blueconnect.abstractions.BlePeripheral
import com.stonygrey.blueconnect.abstractions.BlueConnectException
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.abstractions.ConnectionState
import com.stonygrey.blueconnect.abstractions.LinkSecurityException
import com.stonygrey.blueconnect.abstractions.PacketDetails
import com.stonygrey.blueconnect.abstractions.ScanEventType
import com.stonygrey.blueconnect.abstractions.ThroughputControl
import com.stonygrey.blueconnect.android.AndroidScanner
import com.stonygrey.blueconnect.secure.IdentityKey
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.ClosedReceiveChannelException
import kotlinx.coroutines.launch

/**
 * Runs [AndroidScanner] and its peripherals for the Dart side. Each scan
 * event of the scanner's registry is sent to Dart with the whole
 * advertisement, and each peripheral's connection states and received values
 * are sent under the handle Dart gave it.
 *
 * Every call to Dart is made from [scope], whose dispatcher is the main
 * thread. A call is started undispatched and its reply is not awaited, so
 * the calls reach Dart in the order the scanner and the peripherals produced
 * them, and a slow reply does not hold back the next event.
 */
class BlueconnectNativePlugin : FlutterPlugin, ActivityAware, BlueConnectHostApi, PluginRegistry.RequestPermissionsResultListener {
    private var context: Context? = null
    private var dart: BlueConnectFlutterApi? = null
    private var scope: CoroutineScope? = null
    private var activity: ActivityPluginBinding? = null
    private var scanner: AndroidScanner? = null
    private var identityKeys: List<IdentityKey> = emptyList()
    private val peripherals = HashMap<Long, Connection>()
    private var permissionRequest: CompletableDeferred<Unit>? = null

    /** A peripheral, and the jobs that send its states and its values to Dart. */
    private class Connection(val peripheral: BlePeripheral, val jobs: List<Job>)

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
        dart = BlueConnectFlutterApi(binding.binaryMessenger)
        BlueConnectHostApi.setUp(binding.binaryMessenger, this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        BlueConnectHostApi.setUp(binding.binaryMessenger, null)
        scope?.cancel()
        scope = null
        dart = null
        context = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        activity?.removeRequestPermissionsResultListener(this)
        activity = null
    }

    override suspend fun start(options: OptionsMessage): ScannerInfoMessage {
        requestPermissions()
        val scanner = scanner ?: AndroidScanner(requireNotNull(context), options.toOptions(), requireNotNull(scope)).also {
            it.identityKeys = identityKeys
            forwardEvents(it)
            scanner = it
        }
        translated { scanner.start() }
        return ScannerInfoMessage(throughputControl = true)
    }

    override fun setIdentityKeys(keys: List<IdentityKeyMessage>) {
        identityKeys = keys.map { IdentityKey(it.deviceId, it.slot.toInt(), it.key) }
        scanner?.identityKeys = identityKeys
    }

    override suspend fun seenSince(id: String, sinceMillis: Long, timeoutMillis: Long): Boolean =
        scanner?.seenSince(id, sinceMillis, timeoutMillis.milliseconds) ?: false

    override fun createPeripheral(handle: Long, id: String) {
        val scanner = scanner ?: throw FlutterError("invalid-operation", "The scanner has not been started.", null)
        val advertisement = scanner.current(id)
            ?: throw FlutterError("invalid-operation", "'$id' is no longer in the scan cache.", null)
        val peripheral = translated { scanner.createPeripheral(advertisement) }
        val scope = requireNotNull(scope)
        val states = scope.launch {
            peripheral.states.collect { state -> send { connectionStateChanged(handle, state.toMessage()) } }
        }
        val values = scope.launch {
            try {
                while (true) {
                    val value = peripheral.read()
                    send { received(handle, value) }
                }
            } catch (_: ClosedReceiveChannelException) {
                // close() closed the peripheral's queue.
            }
        }
        peripherals[handle] = Connection(peripheral, listOf(states, values))
    }

    override suspend fun connect(handle: Long): Long {
        val peripheral = peripheral(handle)
        translated { peripheral.connect() }
        return peripheral.mtu.toLong()
    }

    override suspend fun disconnect(handle: Long) {
        val peripheral = peripheral(handle)
        translated { peripheral.disconnect() }
    }

    override suspend fun write(handle: Long, bytes: ByteArray) {
        val peripheral = peripheral(handle)
        translated { peripheral.write(bytes) }
    }

    override fun requestHighThroughput(handle: Long) {
        (peripheral(handle) as? ThroughputControl)?.requestHighThroughput()
    }

    override suspend fun close(handle: Long) {
        val connection = peripherals.remove(handle) ?: return
        try {
            connection.peripheral.close()
        } finally {
            connection.jobs.forEach { it.cancel() }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST) return false
        permissionRequest?.complete(Unit)
        permissionRequest = null
        return true
    }

    /**
     * Requests the Bluetooth permissions that have not been granted, and
     * waits for the answer. Without an activity there is no request, and
     * [AndroidScanner.start] reports the missing grant.
     */
    private suspend fun requestPermissions() {
        val context = context ?: return
        val needed = PERMISSIONS.filter { context.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (needed.isEmpty()) return
        val activity = activity?.activity ?: return
        val request = permissionRequest ?: CompletableDeferred<Unit>().also {
            permissionRequest = it
            activity.requestPermissions(needed.toTypedArray(), PERMISSION_REQUEST)
        }
        request.await()
    }

    private fun forwardEvents(scanner: AndroidScanner) {
        requireNotNull(scope).launch {
            scanner.events.collect { event -> send { scanEvent(event.type.toMessage(), event.advertisement.toMessage()) } }
        }
    }

    /** Starts [call] on the main thread at once, and does not wait for Dart's reply. */
    private fun send(call: suspend BlueConnectFlutterApi.() -> Unit) {
        val dart = dart ?: return
        scope?.launch(start = CoroutineStart.UNDISPATCHED) {
            try {
                dart.call()
            } catch (_: FlutterError) {
                // The engine has gone, or Dart has no listener yet.
            }
        }
    }

    private fun peripheral(handle: Long): BlePeripheral =
        peripherals[handle]?.peripheral ?: throw FlutterError("invalid-operation", "The peripheral has been closed.", null)

    private companion object {
        val PERMISSIONS = listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)

        /** The request code of the permission request; any value unique among the app's plugins. */
        const val PERMISSION_REQUEST = 0x4243

        /**
         * Runs [block] and reports the library's exceptions to Dart under the
         * codes the Dart library reads. Cancellation is not translated.
         */
        inline fun <T> translated(block: () -> T): T =
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: BleTimeoutException) {
                throw FlutterError("timeout", e.message, null)
            } catch (e: LinkSecurityException) {
                throw FlutterError("link-security", e.message, null)
            } catch (e: BlueConnectException) {
                throw FlutterError("transport", e.message, null)
            } catch (e: IllegalStateException) {
                throw FlutterError("invalid-operation", e.message, null)
            }

        fun OptionsMessage.toOptions() = BlueConnectOptions(
            connectTimeout = connectTimeoutMillis.milliseconds,
            connectRetryTimeout = connectRetryTimeoutMillis.milliseconds,
            retryOnlyWhileAdvertising = retryOnlyWhileAdvertising,
            serviceUuid = serviceUuid,
            rxCharacteristicUuid = rxCharacteristicUuid,
            txCharacteristicUuid = txCharacteristicUuid,
            manufacturerCompanyId = manufacturerCompanyId.toInt(),
        )

        fun ScanEventType.toMessage() = when (this) {
            ScanEventType.ADDED -> ScanEventTypeMessage.ADDED
            ScanEventType.UPDATED -> ScanEventTypeMessage.UPDATED
            ScanEventType.EXPIRED -> ScanEventTypeMessage.EXPIRED
        }

        fun ConnectionState.toMessage() = when (this) {
            ConnectionState.CONNECTED -> ConnectionStateMessage.CONNECTED
            ConnectionState.DISCONNECTED -> ConnectionStateMessage.DISCONNECTED
        }

        fun Advertisement.toMessage() = AdvertisementMessage(
            id = id,
            platformId = platformId,
            localName = localName,
            isConnectable = isConnectable,
            isSecured = isSecured,
            model = model.toLong(),
            identityTokens = identityTokens,
            rssiDbm = rssi.valueDbm.toLong(),
            rssiMinDbm = rssi.minDbm.toLong(),
            rssiMaxDbm = rssi.maxDbm.toLong(),
            timestampMillis = timestampMillis,
            status = status.toLong(),
            formatVersion = formatVersion?.toLong(),
            packetCount = packetCount.toLong(),
            firstSeenMillis = firstSeenMillis,
            addressSinceMillis = addressSinceMillis,
            addressesSeen = addressesSeen.toLong(),
            intervalMillis = intervalMillis,
            lowTokenMatches = lowTokenMatches,
            highTokenMatches = highTokenMatches,
            details = packet?.toMessage(),
        )

        fun PacketDetails.toMessage() = PacketDetailsMessage(
            advertisingData = advertisingData,
            scanResponse = scanResponse,
            joinedRecord = joinedRecord,
            isLegacy = isLegacy,
            primaryPhy = primaryPhy?.toLong(),
            secondaryPhy = secondaryPhy?.toLong(),
            txPower = txPowerDbm?.toLong(),
            reportsTxPower = reportsTxPower,
            addressType = when (addressType) {
                AddressType.PUBLIC -> AddressTypeMessage.PUBLIC_ADDRESS
                AddressType.RANDOM -> AddressTypeMessage.RANDOM_ADDRESS
                null -> null
            },
            pduType = pduType,
        )
    }
}
