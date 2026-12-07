/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* The application commands of proto/application.proto. gatt_service.c serves the
 * link commands itself and passes every other request to application_handle().
 * A product replaces application.proto and application.c with its own.
 */
#ifndef APPLICATION_H_
#define APPLICATION_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "link_iface.h"

/* What application_handle() returns to gatt_service.c, which adds the request id
 * and sends the response.
 */
struct application_reply {
	/* A link_Status value from link.pb.h. */
	int status;
	/* The reason for a status other than STATUS_OK, or an empty string. */
	char detail[64];
	/* The encoded application Response. The caller sets result and
	 * result_cap, and application_handle() sets result_len. The length is
	 * 0 when the status is not STATUS_OK.
	 */
	uint8_t *result;
	size_t result_cap;
	size_t result_len;
};

/* Runs the application command in one decrypted request. privilege is the tier
 * of the session that sent it. A command the tier does not permit is refused
 * with STATUS_UNAUTHENTICATED or STATUS_PERMISSION_DENIED, and a request with
 * no application command is refused with STATUS_UNKNOWN_OP.
 */
void application_handle(const uint8_t *frame, size_t len, enum link_privilege privilege,
			struct application_reply *reply);

#endif /* APPLICATION_H_ */
