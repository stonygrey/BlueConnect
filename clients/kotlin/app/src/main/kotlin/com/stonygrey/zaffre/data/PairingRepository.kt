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
import com.stonygrey.blueconnect.verdigris.Privilege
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
enum class Tier(val privilege: Privilege, val title: String, val button: String, val logName: String) {
    LOW(Privilege.LOW, "Low privilege", "Button 2", "Low"),
    HIGH(Privilege.HIGH, "High privilege", "Button 3", "High");

    val key: String get() = name.lowercase()
}

/** The source of a pin: the button ceremony, a USB-provisioned QR, or enrollment. */
enum class CredentialOrigin(val label: String) {
    PAIRED("Paired"),
    PROVISIONED("Provisioned"),
    ENROLLED("Enrolled");

    companion object {
        fun parse(value: String?): CredentialOrigin? = entries.firstOrNull { it.name.equals(value, ignoreCase = true) }
    }
}

/** One tier's pairing with a device, as stored. */
class TierPairing(
    val origin: CredentialOrigin,
    /**
     * A private key that is this app's identity with this one device. It is
     * set only for a provisioned credential, where the QR carried the key.
     * Null means the app's own identity for the tier.
     */
    val identity: ByteArray? = null,
)

/** A paired device, as stored. */
class PairedDevice(
    /** The scanner's id for the device ([AdvertisingIdentity.deviceId]). */
    val id: String,
    /** The device's public key. It is the pin for both tiers. */
    val key: ByteArray,
    /** The name the device advertised when it was paired. */
    val name: String?,
    val low: TierPairing?,
    val high: TierPairing?,
) {
    val displayName: String get() = name ?: BlueConnectConstants.ANONYMOUS_DEVICE_NAME

    operator fun get(tier: Tier): TierPairing? = if (tier == Tier.LOW) low else high

    fun with(tier: Tier, pairing: TierPairing?): PairedDevice =
        if (tier == Tier.LOW) PairedDevice(id, key, name, pairing, high) else PairedDevice(id, key, name, low, pairing)
}

/**
 * The app's pairings. The app can be paired with any number of devices, in
 * either tier or both. Its own identity for a tier is shared by all devices.
 *
 * The pairings are one JSON document in the credential store. After every
 * change the repository gives the scanner the token key of each pairing. The
 * keys are not stored.
 *
 * An endorsement of the app's own identity is optional. It is stored under
 * `zaffre.link.cert.<tier>`, and at start it is read from `noise-<tier>.cert`
 * in [filesDir], as 97 bytes or as hexadecimal text.
 */
class PairingRepository(private val store: CredentialStore, private val scanner: BleScanner, private val filesDir: File) {
    private val identities: Map<Tier, LinkIdentity>
    private val _devices = MutableStateFlow<List<PairedDevice>>(emptyList())
    val devices: StateFlow<List<PairedDevice>> = _devices.asStateFlow()

    init {
        identities = Tier.entries.associateWith { tier ->
            val identity = loadOrGenerateIdentity(tier)
            importEndorsementFile(tier, identity)
            val cert = endorsement(tier, identity)?.let { "${it.size}B" } ?: "none"
            Log.i(TAG, "ZAFFRE-NOISE-PUB: ${tier.logName} ${IoLog.hex(identity.publicKey)} cert=$cert.")
            // Pairings were once stored per tier, one device for the whole
            // app. Those records are deleted and not carried over.
            store.set("zaffre.pair.device.key.${tier.key}", null)
            store.set("zaffre.pair.device.name.${tier.key}", null)
            store.set("zaffre.pair.origin.${tier.key}", null)
            identity
        }
        store.get(DEVICES_KEY)?.let { stored ->
            try {
                _devices.value = decode(stored.toString(Charsets.UTF_8))
            } catch (e: Exception) {
                Log.w(TAG, "The stored pairings could not be read and are ignored.", e)
            }
        }
        publishIdentityKeys()
    }

    /** The id of the last selected paired device, kept between runs. */
    var selectedId: String?
        get() = store.get(SELECTED_KEY)?.toString(Charsets.UTF_8)
        set(value) = store.set(SELECTED_KEY, value?.toByteArray(Charsets.UTF_8))

    fun device(id: String?): PairedDevice? = _devices.value.firstOrNull { it.id == id }

    fun pairing(deviceId: String?, tier: Tier): TierPairing? = device(deviceId)?.get(tier)

    /** The public key of the app's own identity for the tier. */
    fun publicKey(tier: Tier): ByteArray = identities.getValue(tier).publicKey

    /**
     * The security for a normal session: IK against the pin when the app is
     * paired with the device in the tier, and XX otherwise.
     */
    fun security(deviceId: String?, tier: Tier): LinkSecurity {
        val device = device(deviceId)
        val pairing = device?.get(tier) ?: return pairingSecurity(tier)
        // An endorsement names the app's own key, so it is not sent with a
        // provisioned identity.
        return LinkSecurity(identity(pairing, tier), device.key, if (pairing.identity == null) endorsement(tier) else null)
    }

    /** The security for the pairing ceremony: XX, any device key accepted. */
    fun pairingSecurity(tier: Tier): LinkSecurity = LinkSecurity(identities.getValue(tier), null, endorsement(tier))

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
     * Pins the device key for the tier: after the button ceremony (`PAIRED`),
     * after `Enroll` (`ENROLLED`), or from a QR (`PROVISIONED`, with the QR's
     * private key). A null [deviceName] keeps the name the app has. Returns the
     * device id.
     */
    fun record(
        tier: Tier,
        deviceKey: ByteArray,
        deviceName: String?,
        origin: CredentialOrigin = CredentialOrigin.PAIRED,
        identity: ByteArray? = null,
    ): String {
        val id = AdvertisingIdentity.deviceId(deviceKey)
        val existing = device(id)
        val device = PairedDevice(id, deviceKey, deviceName ?: existing?.name, existing?.low, existing?.high)
            .with(tier, TierPairing(origin, identity))
        save(_devices.value.filter { it.id != id } + device)
        Log.i(TAG, "${origin.label} (${tier.logName}) with '${device.displayName}' ($id).")
        return id
    }

    /**
     * Deletes the app's pairing with the device in the tier, and the device's
     * record when no tier is left. A provisioned identity is deleted with
     * its pairing, and scanning the QR again restores it.
     */
    fun clear(deviceId: String, tier: Tier) {
        val device = device(deviceId)?.with(tier, null) ?: return
        val others = _devices.value.filter { it.id != deviceId }
        save(if (device.low != null || device.high != null) others + device else others)
    }

    private fun identity(pairing: TierPairing, tier: Tier): LinkIdentity =
        pairing.identity?.let { runCatching { LinkIdentity(it) }.getOrNull() } ?: identities.getValue(tier)

    private fun save(devices: List<PairedDevice>) {
        store.set(DEVICES_KEY, encode(devices).toByteArray(Charsets.UTF_8))
        _devices.value = devices
        publishIdentityKeys()
    }

    /** Gives the scanner one token key for each device and tier. */
    private fun publishIdentityKeys() {
        scanner.identityKeys = _devices.value.flatMap { device ->
            Tier.entries.mapNotNull { tier ->
                val pairing = device[tier] ?: return@mapNotNull null
                AdvertisingIdentity.deriveKey(identity(pairing, tier), device.key)
                    ?.let { IdentityKey(device.id, if (tier == Tier.LOW) 0 else 1, it) }
            }
        }
    }

    private fun encode(devices: List<PairedDevice>): String {
        fun pairing(p: TierPairing?): Any =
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
                    .put("low", pairing(d.low))
                    .put("high", pairing(d.high)),
            )
        }
        return array.toString()
    }

    private fun decode(text: String): List<PairedDevice> {
        fun pairing(o: JSONObject?): TierPairing? {
            if (o == null) return null
            val origin = CredentialOrigin.parse(o.optString("origin")) ?: CredentialOrigin.PAIRED
            return TierPairing(origin, if (o.isNull("identity")) null else Base64.decode(o.getString("identity"), Base64.NO_WRAP))
        }
        val array = JSONArray(text)
        return (0 until array.length()).map { index ->
            val o = array.getJSONObject(index)
            PairedDevice(
                o.getString("id"),
                Base64.decode(o.getString("key"), Base64.NO_WRAP),
                if (o.isNull("name")) null else o.getString("name"),
                pairing(o.optJSONObject("low")),
                pairing(o.optJSONObject("high")),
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
        private const val DEVICES_KEY = "zaffre.pairings"
        private const val SELECTED_KEY = "zaffre.selected"
    }
}

/** The selected device, as the header on every tab shows it. */
class Selection(
    /** The scanner's id for the device. */
    val id: String,
    /** The name to show. A paired device shows the name it advertised when it was paired. */
    val name: String,
    /** The app's record of the device; null when the app is not paired with it. */
    val paired: PairedDevice?,
)

/**
 * The device selected on the Devices tab, which every other tab works with.
 *
 * The scanner keeps a paired device under one id, so a paired selection
 * survives address changes and is restored when the app next starts. A device
 * the app is not paired with gets a new id after each address change.
 */
class SelectedDevice(private val scanner: BleScanner, private val pairings: PairingRepository, scope: CoroutineScope) {
    /** The selected id and the name the device advertised when it was selected. */
    private val chosen = MutableStateFlow(pairings.device(pairings.selectedId)?.let { it.id to it.displayName })

    val state: StateFlow<Selection?> =
        combine(chosen, pairings.devices) { chosen, _ -> describe(chosen) }
            .stateIn(scope, SharingStarted.Eagerly, describe(chosen.value))

    val id: String? get() = chosen.value?.first

    private fun describe(chosen: Pair<String, String>?): Selection? {
        val (id, name) = chosen ?: return null
        val paired = pairings.device(id)
        return Selection(id, paired?.displayName ?: name, paired)
    }

    /** Selects a device by the id the scanner lists it under. */
    fun select(id: String, name: String) {
        chosen.value = id to name
        if (pairings.device(id) != null) pairings.selectedId = id
    }

    /**
     * Returns the selected device's latest advertisement, to connect to.
     * Throws when nothing is selected, or when the device is not advertising.
     *
     * A paired device is found by its id, which the scanner works out from
     * its tokens. An unpaired device that was selected by a name with a serial
     * number is also found by that name, because its id is its address, and
     * the address changes when pairing mode starts or ends.
     */
    suspend fun find(): Advertisement {
        val (id, name) = chosen.value ?: throw IllegalStateException("No device is selected. Select one on the Devices tab.")
        val now = System.currentTimeMillis()
        scanner.current(id)?.takeIf { now - it.timestampMillis <= SEEN_WITHIN_MILLIS }?.let { return it }
        findByName(name)?.let { return it }
        if (scanner.seenSince(id, now, FIND_TIMEOUT)) scanner.current(id)?.let { return it }
        findByName(name)?.let { return it }
        pairings.device(id)?.let {
            throw BleTransportException(
                "${it.displayName} is not advertising to this app. It may be out of range, or it may have been reset. To pair again, unpair on the Noise tab first.",
            )
        }
        // An unpaired device has a new id after it changes address, so a
        // selection that has stopped advertising is dropped, and the user
        // selects the device again.
        chosen.value = null
        throw BleTransportException("$name is no longer advertising. Select a device on the Devices tab.")
    }

    /**
     * The newest advertisement that carries [name], for an unpaired selection
     * whose name has a serial number. The selection moves to its id.
     */
    private fun findByName(name: String): Advertisement? {
        if (state.value?.paired != null || name == BlueConnectConstants.ANONYMOUS_DEVICE_NAME) return null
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
