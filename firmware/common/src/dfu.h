/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* Firmware update. Zephyr's MCUmgr serves the image and OS command groups, and
 * this file is its only transport: each MCUmgr frame arrives in a McuMgr
 * command from gatt_service.c, which has already decrypted it and checked the
 * session's privilege. MCUmgr's Bluetooth, UART, and shell transports are not
 * built, so no frame reaches MCUmgr outside a Noise session.
 */
#ifndef DFU_H_
#define DFU_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* The longest MCUmgr frame in either direction. Must match the frame bounds in
 * proto/link.options.
 */
#define DFU_FRAME_MAX 2048

enum dfu_result {
	DFU_OK,
	/* The frame is shorter than an SMP header or longer than DFU_FRAME_MAX. */
	DFU_INVALID,
	/* No buffer was free, or MCUmgr did not reply within DFU_REPLY_SECONDS. */
	DFU_FAILED,
};

/* Registers the transport with MCUmgr, and starts the confirm timer if MCUboot
 * started this image on trial.
 */
void dfu_init(void);

/* True once after MCUmgr has accepted the first chunk of an image upload.
 * gatt_service.c then requests a short connection interval for the transfer.
 */
bool dfu_upload_started(void);

/* Passes one frame to MCUmgr and waits for its reply. Call from one thread. */
enum dfu_result dfu_exchange(const uint8_t *req, size_t req_len,
			     uint8_t *rsp, size_t rsp_cap, size_t *rsp_len);

#endif /* DFU_H_ */
