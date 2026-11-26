// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import com.stonygrey.zaffre.data.SelectedDevice
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import android.util.Log
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.BleScanner
import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.secure.LinkIdentity
import com.stonygrey.blueconnect.secure.LinkSecurity
import com.stonygrey.blueconnect.secure.NoiseEnrollmentPayload
import com.stonygrey.blueconnect.secure.NoiseQrPayload
import com.stonygrey.blueconnect.verdigris.VerdigrisException
import com.stonygrey.blueconnect.verdigris.VerdigrisPeripheral
import com.stonygrey.blueconnect.verdigris.Privilege
import com.stonygrey.zaffre.data.CredentialOrigin
import com.stonygrey.zaffre.data.PairingRepository
import com.stonygrey.zaffre.data.Tier
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import verdigris.Verdigris

enum class ToastSeverity { INFO, WARNING, ERROR }

data class Toast(val severity: ToastSeverity, val text: String)

/** The transient messages the app shows as snackbars. */
class Toasts {
    private val _messages = MutableSharedFlow<Toast>(extraBufferCapacity = 8)
    val messages: SharedFlow<Toast> = _messages

    fun info(text: String) = _messages.tryEmit(Toast(ToastSeverity.INFO, text))

    fun warning(text: String) = _messages.tryEmit(Toast(ToastSeverity.WARNING, text))

    fun error(text: String) = _messages.tryEmit(Toast(ToastSeverity.ERROR, text))
}

/** The toast text for [error]. */
fun describe(error: Throwable): String = error.message ?: error.javaClass.simpleName

/**
 * Runs one Verdigris command at a time against the selected device: each
 * command looks the device up in the scan list, opens its own connection,
 * runs, disconnects, and releases the peripheral.
 */
class CommandRunner(
    private val scanner: BleScanner,
    private val options: BlueConnectOptions,
    private val pairings: PairingRepository,
    private val selection: SelectedDevice,
    private val toasts: Toasts,
) {
    private val gate = Mutex()
    private val _isBusy = MutableStateFlow(false)
    val isBusy: StateFlow<Boolean> = _isBusy.asStateFlow()

    /** LED 1 as last reported by the device, per tier page; absent until read. */
    private val _ledOn = MutableStateFlow<Map<Tier, Boolean>>(emptyMap())
    val ledOn: StateFlow<Map<Tier, Boolean>> = _ledOn.asStateFlow()

    /** The pairing card's result line. */
    private val _pairResult = MutableStateFlow<Map<Tier, String>>(emptyMap())
    val pairResult: StateFlow<Map<Tier, String>> = _pairResult.asStateFlow()

    /** Find the selected device, connect, run [body], disconnect, close. The connection is never kept between commands. */
    private suspend fun <T> session(security: LinkSecurity, body: suspend (VerdigrisPeripheral) -> T): T {
        val peripheral = scanner.createPeripheral(selection.find())
        val verdigris = VerdigrisPeripheral(peripheral, options, security)
        try {
            peripheral.connect()
            val result = body(verdigris)
            peripheral.disconnect()
            return result
        } finally {
            verdigris.close()
        }
    }

    /**
     * A command on the session of the app's pairing with the selected device
     * in the tier. A failure becomes an error toast, and null is returned.
     */
    suspend fun <T> run(tier: Tier, body: suspend (VerdigrisPeripheral) -> T): T? {
        if (!gate.tryLock()) return null
        _isBusy.value = true
        try {
            return session(pairings.security(selection.id, tier), body)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Verdigris command failed against '${selection.state.value?.name ?: ""}'.", e)
            toasts.error(describe(e))
            return null
        } finally {
            _isBusy.value = false
            gate.unlock()
        }
    }

    /**
     * Runs [body] with the command gate held, for work that opens its own
     * sessions. A failure becomes an error toast.
     */
    suspend fun exclusive(body: suspend () -> Unit) {
        if (!gate.tryLock()) return
        _isBusy.value = true
        try {
            body()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Failed against '${selection.state.value?.name ?: ""}'.", e)
            toasts.error(describe(e))
        } finally {
            _isBusy.value = false
            gate.unlock()
        }
    }

    suspend fun readLed(tier: Tier) {
        run(tier) { it.getLed() }?.let { on -> _ledOn.update { it + (tier to on) } }
    }

    /** Tap on the LED: read it when unknown, otherwise switch it. */
    suspend fun tapLed(tier: Tier) {
        val current = _ledOn.value[tier]
        if (current == null) {
            readLed(tier)
            return
        }
        run(tier) { it.setLed(!current) }?.let { on -> _ledOn.update { it + (tier to on) } }
    }

    /**
     * The ceremony: an XX session that accepts any device key, then `Pair`,
     * then the button on the board. On Ack the device key is pinned for the
     * tier and the selection moves to the device id.
     */
    suspend fun pair(tier: Tier) {
        if (!gate.tryLock()) return
        _isBusy.value = true
        _pairResult.update { it + (tier to "Press ${tier.button} on the device to confirm…") }
        try {
            val device = selection.find()
            val key = session(pairings.pairingSecurity(tier)) {
                // The marker a hardware test watches for to confirm over USB.
                Log.i(TAG, "ZAFFRE-PAIR: armed ${tier.key}")
                it.pair(tier.privilege)
            }
            val id = pairings.record(tier, key, advertisedName(device))
            selection.select(id, device.localName)
            _pairResult.update { it + (tier to "") }
        } catch (e: VerdigrisException) {
            if (e.status == Verdigris.Status.STATUS_UNAUTHENTICATED) {
                val detail = e.detail
                _pairResult.update {
                    it + (tier to if (detail != null) "Pairing not confirmed: $detail" else "Pairing not confirmed. Press ${tier.button} on the device and try again.")
                }
            } else {
                _pairResult.update { it + (tier to "") }
                toasts.error(describe(e))
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            _pairResult.update { it + (tier to "") }
            toasts.error(describe(e))
        } finally {
            _isBusy.value = false
            gate.unlock()
        }
    }

    /**
     * The name to store for a device: the name it advertised, or null when it
     * advertised none, which leaves the name the app already has.
     */
    private fun advertisedName(device: Advertisement): String? =
        device.localName.takeIf { it != BlueConnectConstants.ANONYMOUS_DEVICE_NAME }

    /**
     * A scanned credential for the tier's card. An `SGNE1` card enrolls the low
     * tier over the air. An `SGNK1` credential is installed with no traffic.
     * Anything else is refused. The device the credential names becomes the
     * selected device.
     */
    suspend fun provision(tier: Tier, text: String) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) {
            toasts.error("Paste the SGNK1 payload first.")
            return
        }
        NoiseEnrollmentPayload.parse(trimmed)?.let { card ->
            if (tier != Tier.LOW) {
                toasts.warning("An enrollment QR enrolls the low tier. Scan it on the low card.")
                return
            }
            enroll(card)
            return
        }
        val credential = NoiseQrPayload.parse(trimmed)
        if (credential == null) {
            toasts.error("That is not a BlueConnect Noise credential (SGNK1) or enrollment (SGNE1) payload.")
            return
        }
        val payloadTier = if (credential.tier == Privilege.HIGH) Tier.HIGH else Tier.LOW
        if (payloadTier != tier) {
            toasts.warning("That QR is the ${payloadTier.key} Noise credential. Scan it on the ${payloadTier.key} card.")
            return
        }
        try {
            // The key is checked before it is stored.
            LinkIdentity(credential.appPrivateKey)
            val id = pairings.record(tier, credential.devicePublicKey, credential.deviceName, CredentialOrigin.PROVISIONED, credential.appPrivateKey)
            selection.select(id, BlueConnectConstants.displayName(credential.deviceName))
        } catch (e: Exception) {
            toasts.error(describe(e))
        }
    }

    /**
     * One IK session as the enrollment key, with the device key from the card
     * pinned, carrying `Enroll` with the low identity's public key. The
     * enrollment key is used for this call and never stored.
     */
    private suspend fun enroll(card: NoiseEnrollmentPayload) {
        if (!gate.tryLock()) return
        _isBusy.value = true
        try {
            val device = selection.find()
            val security = LinkSecurity(LinkIdentity(card.enrollmentPrivateKey), card.devicePublicKey)
            val lowPublicKey = pairings.publicKey(Tier.LOW)
            session(security) { it.enroll(lowPublicKey) }
            val id = pairings.record(Tier.LOW, card.devicePublicKey, card.deviceName ?: advertisedName(device), CredentialOrigin.ENROLLED)
            selection.select(id, device.localName)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Enrollment failed against '${selection.state.value?.name ?: ""}'.", e)
            toasts.error(describe(e))
        } finally {
            _isBusy.value = false
            gate.unlock()
        }
    }

    /**
     * Sends `Unpair` on the pinned session, then deletes the local pairing even
     * if the call failed. The board can be cleared by its button or over USB,
     * and a pairing the device no longer holds would block the next session.
     */
    suspend fun unpair(tier: Tier) {
        val id = selection.id
        if (id == null || pairings.pairing(id, tier) == null) {
            toasts.error("Not paired.")
            return
        }
        if (!gate.tryLock()) return
        _isBusy.value = true
        try {
            session(pairings.security(id, tier)) { it.unpair() }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Device-side unpair (${tier.logName}) failed; clearing the local pairing anyway.", e)
        } finally {
            _isBusy.value = false
            gate.unlock()
        }
        pairings.clear(id, tier)
        _pairResult.update { it + (tier to "") }
    }

    companion object {
        const val TAG = "Zaffre"
    }
}
