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
import com.stonygrey.blueconnect.link.CommandException
import com.stonygrey.blueconnect.link.SecurePeripheral
import com.stonygrey.blueconnect.link.Privilege
import com.stonygrey.zaffre.data.CredentialOrigin
import com.stonygrey.zaffre.data.RegistrationRepository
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
import link.Link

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
 * Runs one command at a time against the selected device. A command uses the
 * session the user opened on the device's page when there is one. Otherwise
 * it looks the device up in the scan list, opens its own connection, runs,
 * disconnects, and releases the peripheral.
 */
class CommandRunner(
    private val scanner: BleScanner,
    private val options: StateFlow<BlueConnectOptions>,
    private val registrations: RegistrationRepository,
    private val selection: SelectedDevice,
    private val deviceSession: DeviceSession,
    private val toasts: Toasts,
) {
    private val gate = Mutex()
    private val _isBusy = MutableStateFlow(false)
    val isBusy: StateFlow<Boolean> = _isBusy.asStateFlow()


    /** The registration card's result line. */
    private val _registerResult = MutableStateFlow<Map<Tier, String>>(emptyMap())
    val registerResult: StateFlow<Map<Tier, String>> = _registerResult.asStateFlow()

    /** Find the selected device, connect, run [body], and close the session, which disconnects. */
    private suspend fun <T> session(security: LinkSecurity, body: suspend (SecurePeripheral) -> T): T {
        val peripheral = scanner.createPeripheral(selection.find())
        val secure = SecurePeripheral(peripheral, options.value, security)
        try {
            peripheral.connect()
            return body(secure)
        } finally {
            secure.close()
        }
    }

    /**
     * A command on the open session, or on a session of the app's registration
     * with the selected device in the tier. A failure becomes an error toast, and null is returned.
     */
    suspend fun <T> run(tier: Tier, body: suspend (SecurePeripheral) -> T): T? {
        if (!gate.tryLock()) return null
        _isBusy.value = true
        try {
            deviceSession.peripheral(selection.id)?.let { open ->
                // A session has one tier, and the device checks each command
                // against it.
                val held = deviceSession.state.value?.tier
                check(held == tier) { "The open session is ${held?.key} privilege. Disconnect to run a ${tier.key} privilege command." }
                return body(open)
            }
            return session(registrations.security(selection.id, tier), body)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Command failed against '${selection.state.value?.name ?: ""}'.", e)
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

    /**
     * The ceremony: an XX session that accepts any device key, then `Register`,
     * then the button on the board. On Ack the device key is pinned for the
     * tier and the selection moves to the device id.
     */
    suspend fun register(tier: Tier) {
        if (!gate.tryLock()) return
        _isBusy.value = true
        val button = DeviceModels.confirmButton(tier)
        _registerResult.update { it + (tier to "Press $button on the device to confirm…") }
        try {
            // Registration needs its own connection, and the device accepts one.
            deviceSession.close()
            val device = selection.find()
            val key = session(registrations.registrationSecurity(tier)) {
                // The marker a hardware test watches for to confirm over USB.
                Log.i(TAG, "ZAFFRE-REGISTER: armed ${tier.key}")
                it.register(tier.privilege)
            }
            val id = registrations.record(tier, key, advertisedName(device))
            selection.select(id, device.localName)
            _registerResult.update { it + (tier to "") }
        } catch (e: CommandException) {
            if (e.status == Link.Status.STATUS_UNAUTHENTICATED) {
                val detail = e.detail
                _registerResult.update {
                    it + (tier to if (detail != null) "Registration not confirmed: $detail" else "Registration not confirmed. Press $button on the device and try again.")
                }
            } else {
                _registerResult.update { it + (tier to "") }
                toasts.error(describe(e))
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            _registerResult.update { it + (tier to "") }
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
            val id = registrations.record(tier, credential.devicePublicKey, credential.deviceName, CredentialOrigin.PROVISIONED, credential.appPrivateKey)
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
            deviceSession.close()
            val device = selection.find()
            val security = LinkSecurity(LinkIdentity(card.enrollmentPrivateKey), card.devicePublicKey)
            val lowPublicKey = registrations.publicKey(Tier.LOW)
            session(security) { it.enroll(lowPublicKey) }
            val id = registrations.record(Tier.LOW, card.devicePublicKey, card.deviceName ?: advertisedName(device), CredentialOrigin.ENROLLED)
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
     * Sends `Unregister` on the pinned session, then deletes the local registration even
     * if the call failed. The board can be cleared by its button or over USB,
     * and a registration the device no longer holds would block the next session.
     * Unregister is complete when the app's record is cleared, because the app then
     * holds no key for the tier. A failed call shows a warning toast, which
     * reports only that the device's slot was not cleared.
     */
    suspend fun unregister(tier: Tier) {
        val id = selection.id
        if (id == null || registrations.registration(id, tier) == null) {
            toasts.error("Not registered.")
            return
        }
        if (!gate.tryLock()) return
        _isBusy.value = true
        try {
            deviceSession.close()
            session(registrations.security(id, tier)) { it.unregister() }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Device-side unregister (${tier.logName}) failed; clearing the local registration anyway.", e)
            toasts.warning("Unregistered. Device not reached.")
        } finally {
            _isBusy.value = false
            gate.unlock()
        }
        registrations.clear(id, tier)
        _registerResult.update { it + (tier to "") }
    }

    /**
     * Opens the session that commands then use, in the high tier when the app
     * is registered in it and in the low tier otherwise. A failure becomes an
     * error toast.
     */
    suspend fun connect() {
        val registered = registrations.device(selection.id)
        val tier = when {
            registered?.high != null -> Tier.HIGH
            registered?.low != null -> Tier.LOW
            else -> {
                toasts.error("Not registered.")
                return
            }
        }
        exclusive { deviceSession.open(tier) }
    }

    suspend fun disconnect() = exclusive { deviceSession.close() }

    companion object {
        const val TAG = "Zaffre"
    }
}
