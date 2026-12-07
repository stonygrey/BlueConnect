// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.secure

import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * What a scanner needs to recognize one registered device: the token key for one
 * privilege slot, and the id to list the device under. A client registered in both
 * slots gives the scanner two keys with the same id.
 */
class IdentityKey(
    /** The id the scanner gives the device at every address. */
    val deviceId: String,
    /** The slot of the advertised tokens the key belongs to: 0 for low, 1 for high. */
    val slot: Int,
    /** The token key. It verifies tokens and cannot open a session. */
    val key: ByteArray,
) {
    /**
     * True when the advertised tokens carry a valid token for this key in its
     * slot. A match is a hint, because a recorded advertisement can be
     * replayed. The link handshake authenticates the device.
     */
    fun matches(identityTokens: ByteArray): Boolean {
        val length = BlueConnectConstants.IDENTITY_TOKEN_LENGTH
        val offset = slot * length
        if (slot < 0 || identityTokens.size < offset + length) return false
        val token = identityTokens.copyOfRange(offset, offset + length)
        val nonce = token.copyOfRange(0, BlueConnectConstants.IDENTITY_TOKEN_NONCE_LENGTH)
        return MessageDigest.isEqual(AdvertisingIdentity.createToken(key, nonce), token)
    }
}

/**
 * Recognizes a registered device from its advertisement. The device's address
 * changes and no bond exists to resolve it. The manufacturer data carries one
 * token per privilege slot: a nonce and a truncated HMAC of it, redrawn with
 * every address.
 *
 * The HMAC key is HKDF-SHA256 (no salt, info `BlueConnectAdv/1`) of the X25519
 * shared secret between this client's static key and the device's. Both sides
 * can compute it once they have pinned each other.
 *
 * The firmware computes the same bytes in `link_adv_tokens`.
 */
object AdvertisingIdentity {
    private val INFO = "BlueConnectAdv/1".toByteArray(Charsets.US_ASCII)

    // The fixed DER headers of an X25519 key (RFC 8410). The JDK and Android
    // take a raw 32-byte key only inside these encodings.
    private val PKCS8_PREFIX = hex("302e020100300506032b656e04220420")
    private val X509_PREFIX = hex("302a300506032b656e032100")

    /**
     * Derives the token key for one registration. Returns null when the peer key
     * is not a usable X25519 public key (e.g. a low-order point), which the
     * device refuses in the same way.
     */
    fun deriveKey(identity: LinkIdentity, peerPublicKey: ByteArray): ByteArray? {
        if (peerPublicKey.size != LinkProtocol.KEY_LENGTH) return null
        val shared = try {
            val factory = KeyFactory.getInstance("XDH")
            val agreement = KeyAgreement.getInstance("XDH")
            agreement.init(factory.generatePrivate(PKCS8EncodedKeySpec(PKCS8_PREFIX + identity.privateKey)))
            agreement.doPhase(factory.generatePublic(X509EncodedKeySpec(X509_PREFIX + peerPublicKey)), true)
            agreement.generateSecret()
        } catch (e: GeneralSecurityException) {
            return null
        } catch (e: IllegalStateException) {
            return null
        }
        if (shared.all { it == 0.toByte() }) return null
        // HKDF with no salt: extract under a key of 32 zero bytes, then one
        // block of expand, which is the 32 bytes wanted.
        val prk = hmac(ByteArray(32), shared)
        shared.fill(0)
        return hmac(prk, INFO + byteArrayOf(1))
    }

    /**
     * The id a scanner gives a recognized device: the first eight bytes of the
     * SHA-256 of the device's public key, in upper-case hex. It is the same for
     * every client and both tiers.
     */
    fun deviceId(devicePublicKey: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(devicePublicKey).take(8).joinToString("") { "%02X".format(it) }

    /**
     * The token a device holding [key] advertises for [nonce]: the nonce,
     * then the first four bytes of HMAC-SHA256 of the nonce.
     */
    fun createToken(key: ByteArray, nonce: ByteArray): ByteArray =
        nonce + hmac(key, nonce).copyOfRange(0, BlueConnectConstants.IDENTITY_TOKEN_TAG_LENGTH)

    private fun hmac(key: ByteArray, data: ByteArray): ByteArray =
        Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(key, "HmacSHA256")) }.doFinal(data)

    private fun hex(text: String): ByteArray = text.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
}
