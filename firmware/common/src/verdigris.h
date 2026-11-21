/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* The Verdigris GATT service. One RX write and TX notify pair carries segmented
 * messages, each a handshake or a sealed payload (link.h).
 */
#ifndef VERDIGRIS_H_
#define VERDIGRIS_H_

#include <zephyr/types.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/uuid.h>

/* Vendor UUID family (base 465F-4625-94D8-37EC5C99BFB3):
 * service ...0001, RX (central writes) ...0002, TX (notify) ...0003.
 * Keep in sync with BlueConnectConstants on the host.
 */
#define VERDIGRIS_SVC_UUID_VAL \
	BT_UUID_128_ENCODE(0x2b200001, 0x465f, 0x4625, 0x94d8, 0x37ec5c99bfb3)
#define VERDIGRIS_RX_UUID_VAL \
	BT_UUID_128_ENCODE(0x2b200002, 0x465f, 0x4625, 0x94d8, 0x37ec5c99bfb3)
#define VERDIGRIS_TX_UUID_VAL \
	BT_UUID_128_ENCODE(0x2b200003, 0x465f, 0x4625, 0x94d8, 0x37ec5c99bfb3)

void verdigris_init(void);

/* GATT write callback → segment queue. */
void verdigris_rx(struct bt_conn *conn, const uint8_t *data, uint16_t len);

/* Drop partial segments, the connection ref, and the link session. */
void verdigris_reset(void);

/* The serial number, persisted. It is advertised as the local name only
 * while the device is in pairing mode (implemented in app_main.c).
 */
uint16_t verdigris_serial_number_get(void);
void verdigris_serial_number_set(uint16_t serial_number);

/* Sets the pairing bits in the advertisement. Call it again when a slot changes
 * occupant, so that the address and the tokens are redrawn.
 */
void verdigris_set_secured(uint8_t flags);

/* Pairing mode shows the serial number in the scan response for a limited time,
 * so a person can tell which device to pair. A device with no slot pinned is
 * always in pairing mode.
 */
#define VERDIGRIS_PAIRING_MODE_SECONDS 60
void verdigris_set_pairing_mode(bool on);
bool verdigris_pairing_mode(void);

/* App-controlled LED 1 state (SetLed command); main.c drives the pin. */
bool verdigris_led_state(void);

#endif /* VERDIGRIS_H_ */
