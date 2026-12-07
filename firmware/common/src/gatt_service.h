/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* The Verdigris GATT service. One RX write and TX notify pair carries segmented
 * messages, each a handshake or a sealed payload (link.h).
 */
#ifndef GATT_SERVICE_H_
#define GATT_SERVICE_H_

#include <zephyr/types.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/uuid.h>

/* LINK_SVC_UUID_VAL, LINK_RX_UUID_VAL, LINK_TX_UUID_VAL, and
 * PRODUCT_COMPANY_ID, which lib/generate writes from lib/product.json.
 */
#include "product.h"

void gatt_service_init(void);

/* GATT write callback → segment queue. */
void gatt_service_rx(struct bt_conn *conn, const uint8_t *data, uint16_t len);

/* Drop partial segments, the connection ref, and the link session. */
void gatt_service_reset(void);

/* The device accepts one connection (CONFIG_BT_MAX_CONN) and does not
 * advertise while it has one, so a central that stays connected and sends
 * nothing prevents every other client from connecting. The device therefore
 * disconnects a central that has sent no request for
 * DEVICE_IDLE_TIMEOUT_SECONDS. The time is counted from the connection and
 * from the response to each request. It is not counted while a request runs
 * (e.g. while Register waits for the button), so the timeout never ends a
 * connection during a request. app_main.c calls gatt_service_connected() when
 * a central connects.
 */
#define DEVICE_IDLE_TIMEOUT_SECONDS 60
void gatt_service_connected(void);

/* The serial number, persisted. It is advertised as the local name only
 * while the device is in registration mode (implemented in app_main.c).
 */
uint16_t device_serial_number_get(void);

/* The time between two advertisements, in milliseconds (implemented in
 * app_main.c). The radio counts the interval in units of 0.625 ms, and the
 * device advertises at the largest count that is not longer than the value.
 * A value set while a client is connected applies when advertising starts
 * again. device_adv_interval_ms_set() takes a value from
 * DEVICE_ADV_INTERVAL_MIN_MS to DEVICE_ADV_INTERVAL_MAX_MS. The upper
 * limit keeps a scan of a few seconds long enough to find the device.
 * app_main.c keeps the value in RAM and starts at
 * DEVICE_ADV_INTERVAL_DEFAULT_MS. A caller that needs the value after a
 * reset stores it and sets it again from its settings handler.
 */
#define DEVICE_ADV_INTERVAL_MIN_MS 20
#define DEVICE_ADV_INTERVAL_MAX_MS 2000
#define DEVICE_ADV_INTERVAL_DEFAULT_MS 100
uint16_t device_adv_interval_ms_get(void);
void device_adv_interval_ms_set(uint16_t interval_ms);

/* Sets the registration bits in the advertisement. Call it again when a slot changes
 * occupant, so that the address and the tokens are redrawn.
 */
void device_set_secured(uint8_t flags);

/* Registration mode shows the serial number in the scan response for a limited time,
 * so a person can tell which device to register. A device with no slot pinned is
 * always in registration mode.
 */
#define DEVICE_REGISTRATION_MODE_SECONDS 60
void device_set_registration_mode(bool on);
bool device_registration_mode(void);

/* app_main.c writes the status LED and the connection LED. On a kit with two
 * LEDs the registration UI writes the same two while a registration waits for its button
 * and during the clear and wipe signals. app_main.c does not write an LED
 * whose bit (BIT(DK_LEDn)) is set by device_leds_suspend(), and writes its
 * own state to that LED again after device_leds_resume(). Both may be
 * called from a timer handler.
 */
void device_leds_suspend(uint32_t leds);
void device_leds_resume(uint32_t leds);

#endif /* GATT_SERVICE_H_ */
