/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* The link contract between the shared BlueConnect dispatcher and the Noise
 * link implementation, firmware/noise/src/link.c. The link's own API
 * (ceremony, provisioning) is in link.h alongside its implementation.
 */
#ifndef LINK_IFACE_H_
#define LINK_IFACE_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* First byte of a reassembled message. Twin of host FrameType. */
#define LINK_TYPE_PLAINTEXT 0x00
#define LINK_TYPE_HANDSHAKE 0x01
#define LINK_TYPE_ENCRYPTED 0x02

#define LINK_KEY_LEN 32
#define LINK_TAG_LEN 16

/* Bits of the advertised status byte, an unauthenticated hint: bits 0 and 1 say
 * which slots are pinned. Bits 7 to 5 are the model code, which app_main.c
 * adds, and bits 4 to 2 are sent as zero. Must match BlueConnectConstants on
 * the host.
 */
#define LINK_STATUS_LOW_SLOT 0x01
#define LINK_STATUS_HIGH_SLOT 0x02

/* One token per slot, low then high: a 4-byte nonce and the first 4 bytes of
 * HMAC-SHA256(K, nonce). K is HKDF-SHA256 (no salt, info "BlueConnectAdv/1") of
 * the X25519 shared secret between the device's static key and the slot's
 * pinned client key. Only that client can compute it.
 */
#define LINK_ADV_TOKEN_NONCE_LEN 4
#define LINK_ADV_TOKEN_TAG_LEN 4
#define LINK_ADV_TOKEN_LEN (LINK_ADV_TOKEN_NONCE_LEN + LINK_ADV_TOKEN_TAG_LEN)
#define LINK_ADV_TOKENS_LEN (2 * LINK_ADV_TOKEN_LEN)

/* Capacity of the dispatcher's handshake reply buffer (a static buffer in
 * gatt_service.c, not stack). XX message 2, the largest reply, is 96 bytes.
 */
#define LINK_HS_OUT_CAP 512

enum link_privilege {
	LINK_PRIV_NONE = 0,
	LINK_PRIV_LOW = 1,
	LINK_PRIV_HIGH = 2,
	/* A session opened with the enrollment key. It is served one command,
	 * Enroll, and is never compared against the tiers.
	 */
	LINK_PRIV_ENROLL = 3,
};

enum link_register_result {
	LINK_REGISTER_OK,
	LINK_REGISTER_UNCONFIRMED,
	LINK_REGISTER_TIER_MISMATCH,
	LINK_REGISTER_NO_SESSION,
	/* The slot was provisioned over USB; no ceremony may touch it. */
	LINK_REGISTER_LOCKED,
};

/* Called by the shared chassis (app_main.c) after settings_load(): the app's
 * src/main.c shim initializes the link implementation and the registration UI.
 */
void link_app_init(void);

void link_reset(void);

/* Writes fresh tokens for both slots. An empty slot gets random bytes, so
 * the layout does not depend on the registration state.
 */
void link_adv_tokens(uint8_t out[LINK_ADV_TOKENS_LEN]);

enum link_privilege link_privilege(void);

/* Handles one handshake message (a LINK_TYPE_HANDSHAKE frame body) and
 * writes the reply, if any, to out. Returns false when the message is
 * rejected, which drops the frame unanswered.
 */
bool link_handshake(const uint8_t *in, size_t in_len,
		    uint8_t *out, size_t out_cap, size_t *out_len);
bool link_encrypt(const uint8_t *in, size_t in_len,
		  uint8_t *out, size_t out_cap, size_t *out_len);
bool link_decrypt(const uint8_t *in, size_t in_len,
		  uint8_t *out, size_t out_cap, size_t *out_len);

enum link_register_result link_register(enum link_privilege privilege);

/* Clears the caller's own slot. Returns false for a slot provisioned over USB
 * and for an enrollment session.
 */
bool link_unregister_slot(enum link_privilege privilege);

/* Pins `key` into the low slot from an enrollment session, replacing any
 * occupant. Returns false for any other session, or when the low slot is
 * USB-provisioned.
 */
bool link_enroll(const uint8_t key[32]);

#endif /* LINK_IFACE_H_ */
