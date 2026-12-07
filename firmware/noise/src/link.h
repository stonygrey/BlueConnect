/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* Noise responder, pins, and privilege. link_iface.h is the contract with the
 * dispatcher. This header adds the ceremony and identity API.
 */
#ifndef LINK_H_
#define LINK_H_

#include "link_iface.h"

void link_init(void);

bool link_session_active(void);
bool link_is_registered(void);
const uint8_t *link_remote_key(void);

bool link_has_identity(void);
const uint8_t *link_static_public(void);
bool link_has_pin(enum link_privilege privilege);
const uint8_t *link_pin(enum link_privilege privilege);

/* Clears made with the kit in hand (USB shell or button hold). The lock is
 * cleared first so that the slot clear succeeds. link_unregister clears both tiers.
 */
void link_unregister(void);
void link_clear_slot(enum link_privilege privilege);

/* USB provisioning: pins a client key into a slot and locks it. A locked slot
 * is not replaced by a ceremony or cleared by Unregister. `bc clear` and the button
 * hold clear the pin and the lock.
 */
bool link_set_pin(enum link_privilege privilege, const uint8_t key[32]);
bool link_slot_locked(enum link_privilege privilege);

/* How a slot came to be occupied. LINK_PRIV_ENROLL reports USB when the
 * enrollment key is present (it has no other way in).
 */
enum link_provenance {
	LINK_PROV_NONE = 0,
	LINK_PROV_USB,
	LINK_PROV_ENROLLED,
};
enum link_provenance link_slot_provenance(enum link_privilege privilege);

/* Replaces the device identity (bc/sk). Refuses when one exists unless `force`,
 * because every phone that pinned the old key then fails its pin check.
 */
bool link_keygen(bool force);

/* Optional endorsement CA root (Ed25519 public key). Without a root,
 * endorsements are not checked. With one, an endorsement must verify or the
 * handshake aborts. An endorsement grants no privilege.
 */
bool link_has_ca_root(void);
const uint8_t *link_ca_root(void);
bool link_set_ca_root(const uint8_t root[32]);
void link_clear_ca_root(void);
bool link_session_endorsed(void);

/* Registration UI / shell: which window is armed (NONE if idle), and the
 * confirmation that was pressed (LOW or HIGH). USB confirm passes the
 * armed privilege so it always matches.
 */
enum link_privilege link_armed(void);
void link_confirm(enum link_privilege pressed);

/* A registration button was pressed with no Register request waiting. The press confirms
 * the next Register request for that privilege if it arrives while registration mode
 * lasts.
 */
void link_confirm_early(enum link_privilege pressed);

#endif /* LINK_H_ */
