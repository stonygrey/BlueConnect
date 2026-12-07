// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.data

import java.io.File
import com.stonygrey.blueconnect.secure.ClientEndorsement
import android.util.Base64
import android.util.Log
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.BleScanner
import com.stonygrey.blueconnect.abstractions.BleTransportException
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import com.stonygrey.blueconnect.secure.AdvertisingIdentity
import com.stonygrey.blueconnect.secure.IdentityKey
import com.stonygrey.blueconnect.core.IoLog
import com.stonygrey.blueconnect.secure.LinkIdentity
import com.stonygrey.blueconnect.secure.LinkSecurity
import com.stonygrey.blueconnect.link.Privilege
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import org.json.JSONArray
import org.json.JSONObject

/** The two privilege tiers, each with its own app identity. */
enum class Tier(val privilege: Privilege, val title: String, val logName: String) {
    LOW(Privilege.LOW, "Low privilege", "Low"),
    HIGH(Privilege.HIGH, "High privilege", "High");

    val key: String get() = name.lowercase()
}

/** The source of a pin: the button ceremony, a USB-provisioned QR, or enrollment. */
enum class CredentialOrigin(val label: String) {
    REGISTERED("Registered"),
    PROVISIONED("Provisioned"),
    ENROLLED("Enrolled");

    companion object {
        fun parse(value: String?): CredentialOrigin? = entries.firstOrNull { it.name.equals(value, ignoreCase = true) }
    }
}

/** One tier's registration with a device, as stored. */
class TierRegistration(
    val origin: CredentialOrigin,
    /**
     * A private key that is this app's identity with this one device. It is
     * set only for a provisioned credential, where the QR carried the key.
     * Null means the app's own identity for the tier.
     */
    val identity: ByteArray? = null,
)

/** A registered device, as stored. */
class RegisteredDevice(
    /** The scanner's id for the device ([AdvertisingIdentity.deviceId]). */
    val id: String,
    /** The device's public key. It is the pin for both tiers. */
    val key: ByteArray,
    /** The name the device advertised when it was registered. */
    val name: String?,
    val low: TierRegistration?,
    val high: TierRegistration?,
) {
    val displayName: String get() = name ?: BlueConnectConstants.ANONYMOUS_DEVICE_NAME

    operator fun get(tier: Tier): TierRegistration? = if (tier == Tier.LOW) low else high

    fun with(tier: Tier, registration: TierRegistration?): RegisteredDevice =
        if (tier == Tier.LOW) RegisteredDevice(id, key, name, registration, high) else RegisteredDevice(id, key, name, low, registration)
}

/**
 * The app's registrations. The app can be registered with any number of devices, in
 * either tier or both. Its own identity for a tier is shared by all devices.
 *
 * The registrations are one JSON document in the credential store. After every
 * change the repository gives the scanner the token key of each registration. The
 * keys are not stored.
 *
 * An endorsement of the app's own identity is optional. It is stored under
 * `zaffre.link.cert.<tier>`, and at start it is read from `noise-<tier>.cert`
 * in [filesDir], as 97 bytes or as hexadecimal text.
 */
class RegistrationRepository(private val store: CredentialStore, private val scanner: BleScanner, private val filesDir: File) {
    private val identities: Map<Tier, LinkIdentity>
    private val _devices = MutableStateFlow<List<RegisteredDevice>>(emptyList())
    val devices: StateFlow<List<RegisteredDevice>> = _devices.asStateFlow()

    init {
        identities = Tier.entries.associateWith { tier ->
            val identity = loadOrGenerateIdentity(tier)
            importEndorsementFile(tier, identity)
            val cert = endorsement(tier, identity)?.let { "${it.size}B" } ?: "none"
            Log.i(TAG, "ZAFFRE-NOISE-PUB: ${tier.logName} ${IoLog.hex(identity.publicKey)} cert=$cert.")
            identity
        }
        store.get(DEVICES_KEY)?.let { stored ->
            try {
                _devices.value = decode(stored.toString(Charsets.UTF_8))
            } catch (e: Exception) {
                Log.w(TAG, "The stored registrations could not be read and are ignored.", e)
            }
        }
        publishIdentityKeys()
    }

    /** The id of the last selected registered device, kept between runs. */
    var selectedId: String?
        get() = store.get(SELECTED_KEY)?.toString(Charsets.UTF_8)
        set(value) = store.set(SELECTED_KEY, value?.toByteArray(Charsets.UTF_8))

    fun device(id: String?): RegisteredDevice? = _devices.value.firstOrNull { it.id == id }

    fun registration(deviceId: String?, tier: Tier): TierRegistration? = device(deviceId)?.get(tier)

    /** The public key of the app's own identity for the tier. */
    fun publicKey(tier: Tier): ByteArray = identities.getValue(tier).publicKey

    /**
     * The security for a normal session: IK against the pin when the app is
     * registered with the device in the tier, and XX otherwise.
     */
    fun security(deviceId: String?, tier: Tier): LinkSecurity {
        val device = device(deviceId)
        val registration = device?.get(tier) ?: return registrationSecurity(tier)
        // An endorsement names the app's own key, so it is not sent with a
        // provisioned identity.
        return LinkSecurity(identity(registration, tier), device.key, if (registration.identity == null) endorsement(tier) else null)
    }

    /** The security for the registration ceremony: XX, any device key accepted. */
    fun registrationSecurity(tier: Tier): LinkSecurity = LinkSecurity(identities.getValue(tier), null, endorsement(tier))

    /** The stored endorsement of the app's own identity for the tier. */
    fun endorsement(tier: Tier): ByteArray? = endorsement(tier, identities.getValue(tier))

    /**
     * Stores an endorsement of the app's own identity for the tier. Returns
     * false, and stores nothing, when [blob] is not an endorsement of that
     * identity's public key.
     */
    fun installEndorsement(blob: ByteArray, tier: Tier): Boolean = installEndorsement(blob, tier, identities.getValue(tier))

    private fun endorsement(tier: Tier, identity: LinkIdentity): ByteArray? =
        store.get(certKey(tier))?.takeIf { ClientEndorsement.isBlob(it, identity.publicKey) }

    private fun installEndorsement(blob: ByteArray, tier: Tier, identity: LinkIdentity): Boolean {
        if (!ClientEndorsement.isBlob(blob, identity.publicKey)) return false
        store.set(certKey(tier), blob)
        Log.i(TAG, "Installed endorsement for ${tier.logName} (${blob.size} B).")
        return true
    }

    private fun certKey(tier: Tier) = "zaffre.link.cert.${tier.key}"

    private fun importEndorsementFile(tier: Tier, identity: LinkIdentity) {
        val file = File(filesDir, "noise-${tier.key}.cert")
        var blob = runCatching { file.readBytes() }.getOrNull() ?: return
        if (blob.size != ClientEndorsement.BLOB_LENGTH) {
            val text = blob.toString(Charsets.UTF_8).trim()
            runCatching { text.chunked(2).map { it.toInt(16).toByte() }.toByteArray() }.getOrNull()?.let { blob = it }
        }
        if (!installEndorsement(blob, tier, identity)) {
            Log.w(TAG, "Ignoring ${file.path}: not an endorsement of this identity.")
        }
    }

    /**
     * Pins the device key for the tier: after the button ceremony (`REGISTERED`),
     * after `Enroll` (`ENROLLED`), or from a QR (`PROVISIONED`, with the QR's
     * private key). A null [deviceName] keeps the name the app has. Returns the
     * device id.
     */
    fun record(
        tier: Tier,
        deviceKey: ByteArray,
        deviceName: String?,
        origin: CredentialOrigin = CredentialOrigin.REGISTERED,
        identity: ByteArray? = null,
    ): String {
        val id = AdvertisingIdentity.deviceId(deviceKey)
        val existing = device(id)
        val device = RegisteredDevice(id, deviceKey, deviceName ?: existing?.name, existing?.low, existing?.high)
            .with(tier, TierRegistration(origin, identity))
        // A serial number belongs to one device for its whole life, and a
        // factory wipe gives the device a new key and so a new id. A record
        // of another id with this name is the device before a wipe, which no
        // device answers to, so it is removed.
        val serialName = device.name?.takeIf { it != BlueConnectConstants.ANONYMOUS_DEVICE_NAME }
        save(_devices.value.filter { it.id != id && (serialName == null || it.name != serialName) } + device)
        Log.i(TAG, "${origin.label} (${tier.logName}) with '${device.displayName}' ($id).")
        return id
    }

    /**
     * Deletes the app's registration with the device in the tier, and the device's
     * record when no tier is left. A provisioned identity is deleted with
     * its registration, and scanning the QR again restores it.
     */
    fun clear(deviceId: String, tier: Tier) {
        val device = device(deviceId)?.with(tier, null) ?: return
        val others = _devices.value.filter { it.id != deviceId }
        save(if (device.low != null || device.high != null) others + device else others)
    }

    private fun identity(registration: TierRegistration, tier: Tier): LinkIdentity =
        registration.identity?.let { runCatching { LinkIdentity(it) }.getOrNull() } ?: identities.getValue(tier)

    private fun save(devices: List<RegisteredDevice>) {
        store.set(DEVICES_KEY, encode(devices).toByteArray(Charsets.UTF_8))
        _devices.value = devices
        publishIdentityKeys()
    }

    /** Gives the scanner one token key for each device and tier. */
    private fun publishIdentityKeys() {
        scanner.identityKeys = _devices.value.flatMap { device ->
            Tier.entries.mapNotNull { tier ->
                val registration = device[tier] ?: return@mapNotNull null
                AdvertisingIdentity.deriveKey(identity(registration, tier), device.key)
                    ?.let { IdentityKey(device.id, if (tier == Tier.LOW) 0 else 1, it) }
            }
        }
    }

    private fun encode(devices: List<RegisteredDevice>): String {
        fun registration(p: TierRegistration?): Any =
            if (p == null) {
                JSONObject.NULL
            } else {
                JSONObject().put("origin", p.origin.name.lowercase()).put("identity", p.identity?.let(::base64) ?: JSONObject.NULL)
            }
        val array = JSONArray()
        for (d in devices) {
            array.put(
                JSONObject()
                    .put("id", d.id)
                    .put("key", base64(d.key))
                    .put("name", d.name ?: JSONObject.NULL)
                    .put("low", registration(d.low))
                    .put("high", registration(d.high)),
            )
        }
        return array.toString()
    }

    private fun decode(text: String): List<RegisteredDevice> {
        fun registration(o: JSONObject?): TierRegistration? {
            if (o == null) return null
            val origin = CredentialOrigin.parse(o.optString("origin")) ?: CredentialOrigin.REGISTERED
            return TierRegistration(origin, if (o.isNull("identity")) null else Base64.decode(o.getString("identity"), Base64.NO_WRAP))
        }
        val array = JSONArray(text)
        return (0 until array.length()).map { index ->
            val o = array.getJSONObject(index)
            RegisteredDevice(
                o.getString("id"),
                Base64.decode(o.getString("key"), Base64.NO_WRAP),
                if (o.isNull("name")) null else o.getString("name"),
                registration(o.optJSONObject("low")),
                registration(o.optJSONObject("high")),
            )
        }
    }

    private fun base64(bytes: ByteArray): String = Base64.encodeToString(bytes, Base64.NO_WRAP)

    private fun loadOrGenerateIdentity(tier: Tier): LinkIdentity {
        val key = "zaffre.link.identity.${tier.key}"
        store.get(key)?.let { stored -> runCatching { LinkIdentity(stored) }.getOrNull()?.let { return it } }
        val identity = LinkIdentity.generate()
        store.set(key, identity.privateKey)
        Log.i(TAG, "Generated ${tier.logName} app link identity ${IoLog.hex(identity.publicKey)}.")
        return identity
    }

    companion object {
        const val TAG = "Zaffre"
        private const val DEVICES_KEY = "zaffre.registrations"
        private const val SELECTED_KEY = "zaffre.selected"
    }
}

/** The selected device, as the app bar and the device page show it. */
class Selection(
    /** The scanner's id for the device. */
    val id: String,
    /** The name to show. A registered device shows the name it advertised when it was registered. */
    val name: String,
    /** The app's record of the device; null when the app is not registered with it. */
    val registered: RegisteredDevice?,
    /** The model code of the device's latest advertisement; 0 when none has been received. */
    val model: Int,
)

/**
 * The device selected in the device list, which every page works with.
 *
 * The scanner keeps a registered device under one id, so a registered selection
 * survives address changes and is restored when the app next starts. A device
 * the app is not registered with gets a new id after each address change.
 */
class SelectedDevice(private val scanner: BleScanner, private val registrations: RegistrationRepository, scope: CoroutineScope) {
    /** The selected id and the name the device advertised when it was selected. */
    private val chosen = MutableStateFlow(registrations.device(registrations.selectedId)?.let { it.id to it.displayName })

    /** The model code of the selected device's latest advertisement. */
    private val model = MutableStateFlow(0)

    val state: StateFlow<Selection?> =
        combine(chosen, registrations.devices, model) { chosen, _, model -> describe(chosen, model) }
            .stateIn(scope, SharingStarted.Eagerly, describe(chosen.value, model.value))

    val id: String? get() = chosen.value?.first

    private fun describe(chosen: Pair<String, String>?, model: Int): Selection? {
        val (id, name) = chosen ?: return null
        val registered = registrations.device(id)
        return Selection(id, registered?.displayName ?: name, registered, model)
    }

    /**
     * Reads the model code from the scanner's entry for the selected device.
     * The code is kept while the device is connected and not advertising.
     */
    fun refreshModel() {
        id?.let { scanner.current(it) }?.let { model.value = it.model }
    }

    /** Selects a device by the id the scanner lists it under. */
    fun select(id: String, name: String) {
        model.value = scanner.current(id)?.model ?: 0
        chosen.value = id to name
        if (registrations.device(id) != null) registrations.selectedId = id
    }

    /**
     * Returns the selected device's latest advertisement, to connect to.
     * Throws when nothing is selected, or when the device is not advertising.
     *
     * A registered device is found by its id, which the scanner works out from
     * its tokens. An unregistered device that was selected by a name with a serial
     * number is also found by that name, because its id is its address, and
     * the address changes when registration mode starts or ends.
     */
    suspend fun find(): Advertisement {
        val (id, name) = chosen.value ?: throw IllegalStateException("No device is selected. Select one in the device list.")
        val now = System.currentTimeMillis()
        scanner.current(id)?.takeIf { now - it.timestampMillis <= SEEN_WITHIN_MILLIS }?.let { return it }
        findByName(name)?.let { return it }
        if (scanner.seenSince(id, now, FIND_TIMEOUT)) scanner.current(id)?.let { return it }
        findByName(name)?.let { return it }
        registrations.device(id)?.let {
            throw BleTransportException(
                "${it.displayName} is not advertising to this app. It may be out of range, or it may have been reset. To register again, unregister on the Security page first.",
            )
        }
        // An unregistered device has a new id after it changes address, so a
        // selection that has stopped advertising is dropped, and the user
        // selects the device again.
        chosen.value = null
        throw BleTransportException("$name is no longer advertising. Select a device in the device list.")
    }

    /**
     * The newest advertisement that carries [name], for an unregistered selection
     * whose name has a serial number. The selection moves to its id.
     */
    private fun findByName(name: String): Advertisement? {
        if (state.value?.registered != null || name == BlueConnectConstants.ANONYMOUS_DEVICE_NAME) return null
        val now = System.currentTimeMillis()
        val found = scanner.peripherals
            .filter { it.localName == name && now - it.timestampMillis <= SEEN_WITHIN_MILLIS }
            .maxByOrNull { it.timestampMillis } ?: return null
        chosen.value = found.id to name
        return found
    }

    private companion object {
        /**
         * How recently a device must have advertised to be connected to
         * without waiting for it to advertise again, and how long that wait is.
         */
        const val SEEN_WITHIN_MILLIS = 5_000L
        val FIND_TIMEOUT = 5.seconds
    }
}
