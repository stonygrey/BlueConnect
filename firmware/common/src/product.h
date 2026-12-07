/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* Written by lib/generate from lib/product.json. Edit lib/product.json and run
 * lib/generate instead of editing this file.
 *
 * PRODUCT_COMPANY_ID leads the manufacturer data of the advertisement. The
 * UUIDs are the link's GATT service, its RX characteristic (the central
 * writes), and its TX characteristic (the peripheral notifies).
 */
#ifndef PRODUCT_H_
#define PRODUCT_H_

#include <zephyr/bluetooth/uuid.h>

#define PRODUCT_COMPANY_ID 0xFFFF

#define LINK_SVC_UUID_VAL \
	BT_UUID_128_ENCODE(0x2b200001, 0x465f, 0x4625, 0x94d8, 0x37ec5c99bfb3)
#define LINK_RX_UUID_VAL \
	BT_UUID_128_ENCODE(0x2b200002, 0x465f, 0x4625, 0x94d8, 0x37ec5c99bfb3)
#define LINK_TX_UUID_VAL \
	BT_UUID_128_ENCODE(0x2b200003, 0x465f, 0x4625, 0x94d8, 0x37ec5c99bfb3)

#endif /* PRODUCT_H_ */
