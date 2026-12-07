/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* The Verdigris GATT service and the link commands of proto/link.proto.
 * Segmentation is in segment.c, the Noise link is firmware/noise/src/link.c
 * behind link_iface.h, and the application commands are in application.c.
 */
#include "gatt_service.h"
#include "segment.h"
#include "link_iface.h"
#include "dfu.h"
#include "application.h"

#include <string.h>

#include <zephyr/kernel.h>
#include <zephyr/logging/log.h>

#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/gatt.h>
#include <zephyr/bluetooth/uuid.h>

#include <pb_decode.h>
#include <pb_encode.h>

#include "src/link.pb.h"

LOG_MODULE_REGISTER(verdigris);

static const struct bt_uuid_128 bc_svc_uuid = BT_UUID_INIT_128(LINK_SVC_UUID_VAL);
static const struct bt_uuid_128 bc_rx_uuid = BT_UUID_INIT_128(LINK_RX_UUID_VAL);
static const struct bt_uuid_128 bc_tx_uuid = BT_UUID_INIT_128(LINK_TX_UUID_VAL);

static ssize_t bc_rx_written(struct bt_conn *conn, const struct bt_gatt_attr *attr,
			     const void *buf, uint16_t len, uint16_t offset, uint8_t flags)
{
	ARG_UNUSED(attr);
	ARG_UNUSED(offset);
	ARG_UNUSED(flags);

	gatt_service_rx(conn, buf, len);
	return len;
}

static void bc_ccc_changed(const struct bt_gatt_attr *attr, uint16_t value)
{
	ARG_UNUSED(attr);
	LOG_DBG("TX notifications %s", value == BT_GATT_CCC_NOTIFY ? "enabled" : "disabled");
}

BT_GATT_SERVICE_DEFINE(bc_svc,
	BT_GATT_PRIMARY_SERVICE((void *)&bc_svc_uuid),
	BT_GATT_CHARACTERISTIC(&bc_rx_uuid.uuid,
			       BT_GATT_CHRC_WRITE | BT_GATT_CHRC_WRITE_WITHOUT_RESP,
			       BT_GATT_PERM_WRITE, NULL, bc_rx_written, NULL),
	BT_GATT_CHARACTERISTIC(&bc_tx_uuid.uuid, BT_GATT_CHRC_NOTIFY,
			       BT_GATT_PERM_NONE, NULL, NULL, NULL),
	BT_GATT_CCC(bc_ccc_changed, BT_GATT_PERM_READ | BT_GATT_PERM_WRITE),
);

static void notify_value(struct bt_conn *conn, const uint8_t *data, size_t len)
{
	for (;;) {
		int err = bt_gatt_notify(conn, &bc_svc.attrs[3], data, len);

		if (err == -EAGAIN || err == -ENOMEM) {
			k_sleep(K_MSEC(5));
			continue;
		}

		if (err) {
			LOG_WRN("Notify failed (err %d); dropping segment", err);
		}

		return;
	}
}

/* The time from queuing the Close response to the disconnect.
 * bt_gatt_notify() returns when the host has queued the response, and Zephyr
 * raises no event when the controller has transmitted it. The controller
 * sends it in the next connection event. The delay is twice the longest
 * connection interval that the device requests
 * (CONFIG_BT_PERIPHERAL_PREF_MAX_INT).
 */
#define CLOSE_DELAY_MS 100

static void disconnect(struct bt_conn *conn, void *data)
{
	const char *cause = data;
	int err = bt_conn_disconnect(conn, BT_HCI_ERR_REMOTE_USER_TERM_CONN);

	if (err == 0) {
		LOG_INF("Disconnecting: %s", cause);
	} else if (err != -ENOTCONN) {
		LOG_WRN("Disconnect failed (err %d)", err);
	}
}

static void idle_expired(struct k_work *work)
{
	ARG_UNUSED(work);

	bt_conn_foreach(BT_CONN_TYPE_LE, disconnect, "no request within the idle timeout");
}

static void close_expired(struct k_work *work)
{
	ARG_UNUSED(work);

	bt_conn_foreach(BT_CONN_TYPE_LE, disconnect, "the client sent Close");
}

/* Both handlers run on the system work queue, which also makes the
 * advertising calls of app_main.c. The device has one connection, so each
 * handler disconnects every connection it finds.
 */
static K_WORK_DELAYABLE_DEFINE(idle_work, idle_expired);
static K_WORK_DELAYABLE_DEFINE(close_work, close_expired);

static void idle_restart(void)
{
	(void)k_work_reschedule(&idle_work, K_SECONDS(DEVICE_IDLE_TIMEOUT_SECONDS));
}

void gatt_service_init(void)
{
	segment_init(notify_value);
	dfu_init();
}

void gatt_service_connected(void)
{
	idle_restart();
}

void gatt_service_rx(struct bt_conn *conn, const uint8_t *data, uint16_t len)
{
	segment_rx(conn, data, len);
}

void gatt_service_reset(void)
{
	(void)k_work_cancel_delayable(&idle_work);
	(void)k_work_cancel_delayable(&close_work);
	segment_reset();
	link_reset();
}

static void send_typed(struct bt_conn *conn, uint8_t type, const uint8_t *payload, size_t len)
{
	static uint8_t msg[SEG_MAX_MESSAGE + 1];

	if (len + 1 > SEG_MAX_MESSAGE) {
		LOG_ERR("Frame payload %u too large", (unsigned)len);
		return;
	}

	msg[0] = type;
	memcpy(msg + 1, payload, len);
	segment_send(conn, msg, len + 1);
}

/* Encodes rsp, appends the tail_len bytes at tail, seals the result, and
 * sends it. The tail is an encoded application Response. A protobuf message is
 * a sequence of fields, so the two encodings together are one message.
 */
static void send_response(struct bt_conn *conn, const link_Response *rsp,
			  const uint8_t *tail, size_t tail_len)
{
	static uint8_t body_buf[SEG_MAX_MESSAGE];
	static uint8_t sealed_buf[SEG_MAX_MESSAGE];
	pb_ostream_t os = pb_ostream_from_buffer(body_buf, sizeof(body_buf));
	size_t sealed_len;

	if (!pb_encode(&os, link_Response_fields, rsp)) {
		LOG_ERR("Response encode failed: %s", PB_GET_ERROR(&os));
		return;
	}

	if (tail_len > sizeof(body_buf) - os.bytes_written) {
		LOG_ERR("Response %u too large", rsp->id);
		return;
	}
	if (tail_len > 0) {
		memcpy(body_buf + os.bytes_written, tail, tail_len);
	}

	if (!link_encrypt(body_buf, os.bytes_written + tail_len,
			  sealed_buf, sizeof(sealed_buf), &sealed_len)) {
		LOG_WRN("Seal failed; dropping response %u", rsp->id);
		return;
	}

	send_typed(conn, LINK_TYPE_ENCRYPTED, sealed_buf, sealed_len);
}

static void refuse(link_Response *rsp, link_Status status, const char *detail)
{
	rsp->status = status;
	strncpy(rsp->detail, detail, sizeof(rsp->detail) - 1);
}

/* Decodes the request with link.proto, which gives its id and its link
 * command. A request with no link command is an application request, and
 * application_handle() decodes the same bytes with application.proto.
 */
static void handle_request(struct bt_conn *conn, const uint8_t *frame, size_t len)
{
	static link_Request req;
	static link_Response rsp;
	static uint8_t result[SEG_MAX_MESSAGE];

	req = (link_Request)link_Request_init_zero;
	rsp = (link_Response)link_Response_init_zero;

	pb_istream_t is = pb_istream_from_buffer(frame, len);

	if (!pb_decode(&is, link_Request_fields, &req)) {
		LOG_WRN("Undecodable request: %s", PB_GET_ERROR(&is));
		return;
	}

	rsp.id = req.id;
	rsp.status = link_Status_STATUS_OK;

	enum link_privilege privilege = link_privilege();
	enum link_privilege required;

	/* An enrollment session is served Enroll and Close and nothing else, and
	 * no other session is served Enroll.
	 */
	if (privilege == LINK_PRIV_ENROLL && req.which_op != link_Request_enroll_tag &&
	    req.which_op != link_Request_close_tag) {
		refuse(&rsp, link_Status_STATUS_PERMISSION_DENIED,
		       "an enrollment session may only Enroll");
		send_response(conn, &rsp, NULL, 0);
		return;
	}
	if (privilege != LINK_PRIV_ENROLL && req.which_op == link_Request_enroll_tag) {
		refuse(&rsp,
		       privilege == LINK_PRIV_NONE ? link_Status_STATUS_UNAUTHENTICATED
						   : link_Status_STATUS_PERMISSION_DENIED,
		       "Enroll needs a session opened with the enrollment key");
		send_response(conn, &rsp, NULL, 0);
		return;
	}

	if (req.which_op == 0) {
		struct application_reply reply = {
			.result = result,
			.result_cap = sizeof(result),
		};

		application_handle(frame, len, privilege, &reply);
		rsp.status = (link_Status)reply.status;
		strncpy(rsp.detail, reply.detail, sizeof(rsp.detail) - 1);
		send_response(conn, &rsp, result, reply.result_len);
		return;
	}

	switch (req.which_op) {
	case link_Request_register_client_tag:
	case link_Request_enroll_tag:
	case link_Request_close_tag:
		required = LINK_PRIV_NONE;
		break;
	case link_Request_unregister_client_tag:
		required = LINK_PRIV_LOW;
		break;
	default:
		required = LINK_PRIV_HIGH;
		break;
	}

	if (privilege < required) {
		if (privilege == LINK_PRIV_NONE) {
			refuse(&rsp, link_Status_STATUS_UNAUTHENTICATED,
			       "register with the device first");
		} else {
			refuse(&rsp, link_Status_STATUS_PERMISSION_DENIED,
			       "high privilege required");
		}
		send_response(conn, &rsp, NULL, 0);
		return;
	}

	switch (req.which_op) {
	case link_Request_register_client_tag:
		switch (link_register(req.op.register_client.privilege == link_Privilege_PRIVILEGE_HIGH
					  ? LINK_PRIV_HIGH
					  : LINK_PRIV_LOW)) {
		case LINK_REGISTER_OK:
			rsp.which_result = link_Response_ack_tag;
			break;
		case LINK_REGISTER_TIER_MISMATCH:
			refuse(&rsp, link_Status_STATUS_UNAUTHENTICATED,
			       "privilege confirmation mismatch (first button=low, second button=high)");
			break;
		case LINK_REGISTER_LOCKED:
			refuse(&rsp, link_Status_STATUS_PERMISSION_DENIED,
			       "slot is locked (USB-provisioned or enrolled)");
			break;

		default:
			refuse(&rsp, link_Status_STATUS_UNAUTHENTICATED,
			       "registration was not confirmed on the device");
			break;
		}
		break;

	case link_Request_enroll_tag:
		if (req.op.enroll.client_public_key.size != 32) {
			refuse(&rsp, link_Status_STATUS_INVALID_ARGUMENT,
			       "client_public_key must be 32 bytes");
		} else if (link_enroll(req.op.enroll.client_public_key.bytes)) {
			rsp.which_result = link_Response_ack_tag;
		} else {
			refuse(&rsp, link_Status_STATUS_PERMISSION_DENIED,
			       "enrollment refused (low slot is provisioned over USB)");
		}
		break;

	case link_Request_unregister_client_tag:
		if (link_unregister_slot(privilege)) {
			rsp.which_result = link_Response_ack_tag;
		} else {
			refuse(&rsp, link_Status_STATUS_PERMISSION_DENIED,
			       "slot is provisioned over USB - clear it there");
		}
		break;

	case link_Request_mcumgr_tag: {
		size_t frame_len = 0;

		switch (dfu_exchange(req.op.mcumgr.frame.bytes, req.op.mcumgr.frame.size,
				     rsp.result.mcumgr.frame.bytes,
				     sizeof(rsp.result.mcumgr.frame.bytes), &frame_len)) {
		case DFU_OK:
			rsp.which_result = link_Response_mcumgr_tag;
			rsp.result.mcumgr.frame.size = frame_len;
			/* An image is about 350 kB. A 15 ms interval, the shortest
			 * one iOS grants, shortens the transfer. Other sessions keep
			 * the interval the central chose. The connection closes when
			 * the device resets into the new image.
			 */
			if (dfu_upload_started()) {
				int err = bt_conn_le_param_update(conn, BT_LE_CONN_PARAM(12, 12, 0, 400));

				if (err && err != -EALREADY) {
					LOG_WRN("Connection interval request failed (err %d)", err);
				}
			}
			break;
		case DFU_INVALID:
			refuse(&rsp, link_Status_STATUS_INVALID_ARGUMENT, "not an MCUmgr frame");
			break;
		default:
			refuse(&rsp, link_Status_STATUS_INTERNAL, "MCUmgr did not reply");
			break;
		}
		break;
	}

	case link_Request_close_tag:
		rsp.which_result = link_Response_ack_tag;
		break;

	default:
		refuse(&rsp, link_Status_STATUS_UNKNOWN_OP, "unknown op");
		break;
	}

	send_response(conn, &rsp, NULL, 0);

	if (req.which_op == link_Request_close_tag) {
		(void)k_work_reschedule(&close_work, K_MSEC(CLOSE_DELAY_MS));
	}
}

static void gatt_service_thread(void)
{
	static uint8_t pdu[SEG_ATT_MAX];
	static uint8_t message[SEG_MAX_MESSAGE];
	static uint8_t plain[SEG_MAX_MESSAGE];
	static uint8_t hs_out[LINK_HS_OUT_CAP];
	size_t pdu_len, msg_len, out_len;
	struct bt_conn *conn;

	for (;;) {
		segment_wait();

		while (segment_take(pdu, &pdu_len, &conn)) {
			if (!conn) {
				continue;
			}

			if (segment_feed(conn, pdu, pdu_len, message, &msg_len) &&
			    msg_len > 0) {
				uint8_t type = message[0];
				const uint8_t *body = message + 1;
				size_t body_len = msg_len - 1;

				switch (type) {
				case LINK_TYPE_PLAINTEXT:
					LOG_WRN("Plaintext frame rejected");
					break;

				case LINK_TYPE_HANDSHAKE:
					if (link_handshake(body, body_len, hs_out,
							   sizeof(hs_out), &out_len) &&
					    out_len > 0) {
						send_typed(conn, type, hs_out, out_len);
					}
					break;

				case LINK_TYPE_ENCRYPTED:
					if (link_decrypt(body, body_len, plain,
							 sizeof(plain), &out_len)) {
						struct bt_conn_info info;

						/* The idle time is not counted while the
						 * request runs. It starts again after the
						 * response, unless the central disconnected
						 * while the request ran.
						 */
						(void)k_work_cancel_delayable(&idle_work);
						handle_request(conn, plain, out_len);
						if (bt_conn_get_info(conn, &info) == 0 &&
						    info.state == BT_CONN_STATE_CONNECTED) {
							idle_restart();
						}
					}
					break;

				default:
					LOG_WRN("Unknown frame type 0x%02x", type);
					break;
				}
			}

			bt_conn_unref(conn);
		}
	}
}

K_THREAD_DEFINE(gatt_service_thread_id, 4096, gatt_service_thread, NULL, NULL, NULL, 7, 0, 0);
