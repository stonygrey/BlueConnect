/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* The application commands of proto/application.proto, decoded and encoded
 * with nanopb. gatt_service.c calls application_handle() for a request that
 * carries no link command.
 */
#include "application.h"
#include "gatt_service.h"

#include <errno.h>
#include <string.h>

#include <zephyr/device.h>
#include <zephyr/devicetree.h>
#include <zephyr/drivers/sensor.h>
#include <zephyr/kernel.h>
#include <zephyr/logging/log.h>
#include <zephyr/settings/settings.h>

#include <pb_decode.h>
#include <pb_encode.h>

#include "src/application.pb.h"
#include "src/link.pb.h"

LOG_MODULE_REGISTER(application);

/* The chip's temperature sensor. The nRF5340 application core has none, and
 * GetTemperature is refused on that board.
 */
#if DT_HAS_COMPAT_STATUS_OKAY(nordic_nrf_temp)
static const struct device *const temp_dev = DEVICE_DT_GET_ANY(nordic_nrf_temp);
#else
static const struct device *const temp_dev;
#endif

/* SetAdvertisingInterval stores the interval under this key, and
 * settings_load() in app_main.c passes the stored value to
 * application_setting(), which sets it before the device first advertises.
 */
#define ADV_INTERVAL_SETTING "app/advint"

static int application_setting(const char *name, size_t len, settings_read_cb read_cb,
			       void *cb_arg)
{
	uint16_t stored;

	if (strcmp(name, "advint") == 0 && len == sizeof(stored) &&
	    read_cb(cb_arg, &stored, len) == (ssize_t)len &&
	    stored >= DEVICE_ADV_INTERVAL_MIN_MS && stored <= DEVICE_ADV_INTERVAL_MAX_MS) {
		device_adv_interval_ms_set(stored);
	}

	return 0;
}

SETTINGS_STATIC_HANDLER_DEFINE(application_settings, "app", NULL, application_setting, NULL,
			       NULL);

static void refuse(struct application_reply *reply, int status, const char *detail)
{
	reply->status = status;
	strncpy(reply->detail, detail, sizeof(reply->detail) - 1);
}

/* The lowest tier that may run a command. A command that is not listed needs
 * the high tier.
 */
static enum link_privilege required_privilege(pb_size_t op)
{
	switch (op) {
	case application_Request_get_temperature_tag:
		return LINK_PRIV_LOW;
	default:
		return LINK_PRIV_HIGH;
	}
}

/* Takes one sample from the sensor and writes it to celsius. */
static int temperature_read(double *celsius)
{
	struct sensor_value value;
	int err;

	if (temp_dev == NULL || !device_is_ready(temp_dev)) {
		return -ENODEV;
	}

	err = sensor_sample_fetch_chan(temp_dev, SENSOR_CHAN_DIE_TEMP);
	if (err == 0) {
		err = sensor_channel_get(temp_dev, SENSOR_CHAN_DIE_TEMP, &value);
	}
	if (err == 0) {
		*celsius = sensor_value_to_double(&value);
	}

	return err;
}

void application_handle(const uint8_t *frame, size_t len, enum link_privilege privilege,
			struct application_reply *reply)
{
	static application_Request req;
	static application_Response rsp;

	req = (application_Request)application_Request_init_zero;
	rsp = (application_Response)application_Response_init_zero;

	reply->status = link_Status_STATUS_OK;
	reply->detail[0] = '\0';
	reply->result_len = 0;

	pb_istream_t is = pb_istream_from_buffer(frame, len);

	if (!pb_decode(&is, application_Request_fields, &req)) {
		LOG_WRN("Undecodable request: %s", PB_GET_ERROR(&is));
		refuse(reply, link_Status_STATUS_INVALID_ARGUMENT, "undecodable request");
		return;
	}

	if (req.which_op == 0) {
		refuse(reply, link_Status_STATUS_UNKNOWN_OP, "unknown op");
		return;
	}

	if (privilege < required_privilege(req.which_op)) {
		if (privilege == LINK_PRIV_NONE) {
			refuse(reply, link_Status_STATUS_UNAUTHENTICATED,
			       "register with the device first");
		} else {
			refuse(reply, link_Status_STATUS_PERMISSION_DENIED,
			       "high privilege required");
		}
		return;
	}

	switch (req.which_op) {
	case application_Request_get_temperature_tag: {
		double celsius;
		int err = temperature_read(&celsius);

		if (err == -ENODEV) {
			refuse(reply, link_Status_STATUS_UNKNOWN_OP,
			       "this board has no temperature sensor");
			return;
		}
		if (err) {
			LOG_ERR("Temperature read failed (err %d)", err);
			refuse(reply, link_Status_STATUS_INTERNAL, "temperature read failed");
			return;
		}
		rsp.which_result = application_Response_temperature_tag;
		rsp.result.temperature.celsius = celsius;
		break;
	}

	case application_Request_get_advertising_interval_tag:
		rsp.which_result = application_Response_advertising_interval_tag;
		rsp.result.advertising_interval.interval_ms = device_adv_interval_ms_get();
		break;

	case application_Request_set_advertising_interval_tag: {
		uint32_t interval_ms = req.op.set_advertising_interval.interval_ms;

		if (interval_ms < DEVICE_ADV_INTERVAL_MIN_MS ||
		    interval_ms > DEVICE_ADV_INTERVAL_MAX_MS) {
			refuse(reply, link_Status_STATUS_OUT_OF_RANGE,
			       "interval_ms must be from 20 to 2000");
			return;
		}
		uint16_t stored = (uint16_t)interval_ms;

		device_adv_interval_ms_set(stored);
		(void)settings_save_one(ADV_INTERVAL_SETTING, &stored, sizeof(stored));
		rsp.which_result = application_Response_advertising_interval_tag;
		rsp.result.advertising_interval.interval_ms = device_adv_interval_ms_get();
		break;
	}

	default:
		refuse(reply, link_Status_STATUS_UNKNOWN_OP, "unknown op");
		return;
	}

	pb_ostream_t os = pb_ostream_from_buffer(reply->result, reply->result_cap);

	if (!pb_encode(&os, application_Response_fields, &rsp)) {
		LOG_ERR("Response encode failed: %s", PB_GET_ERROR(&os));
		refuse(reply, link_Status_STATUS_INTERNAL, "response encode failed");
		return;
	}

	reply->result_len = os.bytes_written;
}
