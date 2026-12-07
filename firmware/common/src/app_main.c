/*
 * Copyright (c) 2018 Nordic Semiconductor ASA
 * Modifications Copyright © 2026 Stony Grey LLC.
 *
 * SPDX-License-Identifier: LicenseRef-Nordic-5-Clause
 */

/** @file
 *  @brief Nordic UART Service sample, extended into the BlueConnect firmware.
 *  The app supplies link_app_init() (link_iface.h) from its src/main.c.
 */
#include <uart_async_adapter.h>

#include <zephyr/types.h>
#include <zephyr/kernel.h>
#include <zephyr/drivers/uart.h>

#include <zephyr/device.h>
#include <zephyr/devicetree.h>
#include <soc.h>

#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/bluetooth/uuid.h>
#include <zephyr/bluetooth/gatt.h>
#include <zephyr/bluetooth/hci.h>

#ifndef CONFIG_BLUECONNECT
#include <bluetooth/services/nus.h>
#endif

#include <dk_buttons_and_leds.h>

#include <zephyr/settings/settings.h>

#include <stdio.h>
#include <string.h>

#include <zephyr/logging/log.h>

#ifdef CONFIG_BLUECONNECT
#include "gatt_service.h"
#include "link_iface.h"
#include <zephyr/random/random.h>
#endif

#define LOG_MODULE_NAME peripheral_uart
LOG_MODULE_REGISTER(LOG_MODULE_NAME);

#define STACKSIZE CONFIG_BT_NUS_THREAD_STACK_SIZE
#define PRIORITY 7

#define DEVICE_NAME CONFIG_BT_DEVICE_NAME
#define DEVICE_NAME_LEN	(sizeof(DEVICE_NAME) - 1)

#define RUN_STATUS_LED DK_LED1
#define RUN_LED_BLINK_INTERVAL 1000

#define CON_STATUS_LED DK_LED2

#define KEY_PASSKEY_ACCEPT DK_BTN1_MSK
#define KEY_PASSKEY_REJECT DK_BTN2_MSK

#define UART_BUF_SIZE CONFIG_BT_NUS_UART_BUFFER_SIZE
#define UART_WAIT_FOR_BUF_DELAY K_MSEC(50)
#define UART_WAIT_FOR_RX CONFIG_BT_NUS_UART_RX_WAIT_TIME

static K_SEM_DEFINE(ble_init_ok, 0, 1);

static struct bt_conn *current_conn;
static struct bt_conn *auth_conn;

#if DT_HAS_CHOSEN(nordic_nus_uart)
#define NUS_UART_NODE DT_CHOSEN(nordic_nus_uart)
#elif DT_HAS_CHOSEN(zephyr_shell_uart)
#define NUS_UART_NODE DT_CHOSEN(zephyr_shell_uart)
#else
#error "No NUS UART: add chosen 'nordic,nus-uart' to devicetree (e.g. in a board overlay)."
#endif
static const struct device *uart = DEVICE_DT_GET(NUS_UART_NODE);
static struct k_work_delayable uart_work;

struct uart_data_t {
	void *fifo_reserved;
	uint8_t data[UART_BUF_SIZE];
	uint16_t len;
};

static K_FIFO_DEFINE(fifo_uart_tx_data);
static K_FIFO_DEFINE(fifo_uart_rx_data);

#ifdef CONFIG_BLUECONNECT
/* The advertisement has one layout in every state: flags, then manufacturer
 * data with the company id (2 bytes), status (1), format version (1), a
 * low-slot token (8), and a high-slot token (8).
 *
 * Company id 0xFFFF is the test value and must match
 * BlueConnectOptions.ManufacturerCompanyId. Status bit 0 is set when the low
 * slot is pinned and bit 1 when the high slot is. A token lets the client
 * pinned in that slot recognize the device (link_adv_tokens).
 *
 * Status bits 7 to 5 are the model code, CONFIG_BLUECONNECT_MODEL, which each
 * file under firmware/noise/boards sets. A client shows the kit's name from it.
 * Code 0 states no model. Bits 4 to 2 are reserved and sent as 0.
 *
 * The format version stays 1 with the model code added. The length and the
 * offsets are the same, and every client tests bits 0 and 1 of the status
 * byte singly, so a client built before the model code reads this
 * advertisement as it read the old one.
 *
 * The scan response carries the service UUID and, in registration mode only, the
 * serial number as the local name.
 *
 * The tokens are redrawn with every new address, and the address is redrawn
 * whenever the advertisement changes. Otherwise an observer could link the old
 * address to the new one.
 */
#define ADV_FORMAT_VERSION 0x01
#define ADV_MSD_STATUS 2
#define ADV_MSD_TOKENS 4
#define ADV_STATUS_MODEL_SHIFT 5
#define REGISTRATION_MODE_SECONDS DEVICE_REGISTRATION_MODE_SECONDS

static uint8_t adv_msd[ADV_MSD_TOKENS + LINK_ADV_TOKENS_LEN] = {
	PRODUCT_COMPANY_ID & 0xff, PRODUCT_COMPANY_ID >> 8, 0x00, ADV_FORMAT_VERSION,
};
/* The serial number as advertised: up to five digits. */
static char adv_local_name[8];
static uint16_t device_serial_number;
static bool have_serial_number;
/* The advertising interval in milliseconds. adv_work reads it when it creates
 * the advertising set.
 */
static uint16_t device_adv_interval_ms = DEVICE_ADV_INTERVAL_DEFAULT_MS;

static const struct bt_data ad[] = {
	BT_DATA_BYTES(BT_DATA_FLAGS, (BT_LE_AD_GENERAL | BT_LE_AD_NO_BREDR)),
	BT_DATA(BT_DATA_MANUFACTURER_DATA, adv_msd, sizeof(adv_msd)),
};

static struct bt_data sd[] = {
	BT_DATA_BYTES(BT_DATA_UUID128_ALL, LINK_SVC_UUID_VAL),
	BT_DATA(BT_DATA_NAME_COMPLETE, adv_local_name, 0),
};

/* Written from the command, shell, and button threads; read by adv_work on
 * the system work queue, which makes every advertising call. adv_status has
 * the two slot bits only, so 0 means that no slot is pinned. The model code is
 * added where the status byte is written (adv_refresh_data).
 */
static atomic_t adv_status;
static atomic_t adv_registration_mode;
static atomic_t adv_readdress;
/* 0 until main() has run settings_load(). advertising_start() submits no work
 * before then, so a settings handler that calls a setter in this file changes
 * the value only, and the first advertising set is created with it.
 */
static atomic_t adv_allowed;
static struct bt_le_ext_adv *adv_set;

static void advertising_start(void);

static void adv_changed(void)
{
	atomic_set(&adv_readdress, 1);
	advertising_start();
}

/* Registration mode started or ended. A device with no slot pinned shows its name
 * either way, so its advertisement does not change and it keeps its address.
 */
static void registration_mode_changed(void)
{
	if (atomic_get(&adv_status) != 0) {
		adv_changed();
	}
}

static void registration_mode_expired(struct k_work *work)
{
	ARG_UNUSED(work);

	if (atomic_set(&adv_registration_mode, 0)) {
		LOG_INF("Registration mode ended");
		registration_mode_changed();
	}
}

static K_WORK_DELAYABLE_DEFINE(registration_mode_work, registration_mode_expired);

void device_set_registration_mode(bool on)
{
	if (on) {
		k_work_reschedule(&registration_mode_work, K_SECONDS(REGISTRATION_MODE_SECONDS));
		if (!atomic_set(&adv_registration_mode, 1)) {
			LOG_INF("Registration mode: advertising the serial number for %d s",
				REGISTRATION_MODE_SECONDS);
			registration_mode_changed();
		}
	} else {
		k_work_cancel_delayable(&registration_mode_work);
		if (atomic_set(&adv_registration_mode, 0)) {
			LOG_INF("Registration mode ended");
			registration_mode_changed();
		}
	}
}

bool device_registration_mode(void)
{
	return atomic_get(&adv_registration_mode) || atomic_get(&adv_status) == 0;
}

uint16_t device_serial_number_get(void)
{
	return device_serial_number;
}

uint16_t device_adv_interval_ms_get(void)
{
	return device_adv_interval_ms;
}

/* adv_changed() makes adv_work delete the advertising set and create it again
 * with the new interval.
 */
void device_adv_interval_ms_set(uint16_t interval_ms)
{
	device_adv_interval_ms = interval_ms;
	LOG_INF("Advertising interval set to %u ms", device_adv_interval_ms);
	adv_changed();
}

/* Sets the status bits (bit 0 low, bit 1 high). Also called when a slot changes
 * occupant, which changes its token key.
 */
void device_set_secured(uint8_t flags)
{
	atomic_set(&adv_status, flags);
	adv_changed();
}

static int chassis_setting(const char *name, size_t len, settings_read_cb read_cb, void *cb_arg)
{
	if (strcmp(name, "serial") == 0 && len == sizeof(device_serial_number) &&
	    read_cb(cb_arg, &device_serial_number, len) == (ssize_t)len) {
		have_serial_number = true;
	}

	return 0;
}

SETTINGS_STATIC_HANDLER_DEFINE(bcd_settings, "bcd", NULL, chassis_setting, NULL, NULL);

/* Draws new tokens and applies the current status and name visibility. */
static void adv_refresh_data(void)
{
	bool named = device_registration_mode();
	int err;

	adv_msd[ADV_MSD_STATUS] = (uint8_t)atomic_get(&adv_status) |
					(CONFIG_BLUECONNECT_MODEL << ADV_STATUS_MODEL_SHIFT);
	link_adv_tokens(&adv_msd[ADV_MSD_TOKENS]);

	snprintf(adv_local_name, sizeof(adv_local_name), "%04u", device_serial_number);
	sd[1].data_len = strlen(adv_local_name);

	err = bt_le_ext_adv_set_data(adv_set, ad, ARRAY_SIZE(ad), sd, named ? 2 : 1);
	if (err) {
		LOG_ERR("Advertising data update failed (err %d)", err);
	}
}

/* Called when CONFIG_BT_RPA_TIMEOUT elapses. An anonymous advertisement gets a
 * new address and new tokens. A named one keeps its address, because the serial
 * number already identifies the device and a new address would list it twice in
 * a scanner.
 */
static bool adv_rpa_expired(struct bt_le_ext_adv *adv)
{
	ARG_UNUSED(adv);

	if (device_registration_mode()) {
		return false;
	}

	adv_refresh_data();
	return true;
}

static const struct bt_le_ext_adv_cb adv_cb = {
	.rpa_expired = adv_rpa_expired,
};

/* The LEDs that the registration UI writes for the time being, as BIT(DK_LEDn). */
static atomic_t leds_suspended;

void device_leds_suspend(uint32_t leds)
{
	atomic_or(&leds_suspended, leds);
}

/* main() writes both LEDs again on its next pass, at most 250 ms later. */
void device_leds_resume(uint32_t leds)
{
	atomic_and(&leds_suspended, ~leds);
}
#else
static const struct bt_data ad[] = {
	BT_DATA_BYTES(BT_DATA_FLAGS, (BT_LE_AD_GENERAL | BT_LE_AD_NO_BREDR)),
	BT_DATA(BT_DATA_NAME_COMPLETE, DEVICE_NAME, DEVICE_NAME_LEN),
};

static const struct bt_data sd[] = {
	BT_DATA_BYTES(BT_DATA_UUID128_ALL, BT_UUID_NUS_VAL),
};
#endif

#ifdef CONFIG_UART_ASYNC_ADAPTER
UART_ASYNC_ADAPTER_INST_DEFINE(async_adapter);
#else
#define async_adapter NULL
#endif

static void uart_cb(const struct device *dev, struct uart_event *evt, void *user_data)
{
	ARG_UNUSED(dev);

	static size_t aborted_len;
	struct uart_data_t *buf;
	static uint8_t *aborted_buf;
	static bool disable_req;

	switch (evt->type) {
	case UART_TX_DONE:
		LOG_DBG("UART_TX_DONE");
		if ((evt->data.tx.len == 0) ||
		    (!evt->data.tx.buf)) {
			return;
		}

		if (aborted_buf) {
			buf = CONTAINER_OF(aborted_buf, struct uart_data_t,
					   data[0]);
			aborted_buf = NULL;
			aborted_len = 0;
		} else {
			buf = CONTAINER_OF(evt->data.tx.buf, struct uart_data_t,
					   data[0]);
		}

		k_free(buf);

		buf = k_fifo_get(&fifo_uart_tx_data, K_NO_WAIT);
		if (!buf) {
			return;
		}

		if (uart_tx(uart, buf->data, buf->len, SYS_FOREVER_MS)) {
			LOG_WRN("Failed to send data over UART");
		}

		break;

	case UART_RX_RDY:
		LOG_DBG("UART_RX_RDY");
		buf = CONTAINER_OF(evt->data.rx.buf, struct uart_data_t, data[0]);
		buf->len += evt->data.rx.len;

		if (disable_req) {
			return;
		}

		if ((evt->data.rx.buf[buf->len - 1] == '\n') ||
		    (evt->data.rx.buf[buf->len - 1] == '\r')) {
			disable_req = true;
			uart_rx_disable(uart);
		}

		break;

	case UART_RX_DISABLED:
		LOG_DBG("UART_RX_DISABLED");
		disable_req = false;

		buf = k_malloc(sizeof(*buf));
		if (buf) {
			buf->len = 0;
		} else {
			LOG_WRN("Not able to allocate UART receive buffer");
			k_work_reschedule(&uart_work, UART_WAIT_FOR_BUF_DELAY);
			return;
		}

		uart_rx_enable(uart, buf->data, sizeof(buf->data),
			       UART_WAIT_FOR_RX);

		break;

	case UART_RX_BUF_REQUEST:
		LOG_DBG("UART_RX_BUF_REQUEST");
		buf = k_malloc(sizeof(*buf));
		if (buf) {
			buf->len = 0;
			uart_rx_buf_rsp(uart, buf->data, sizeof(buf->data));
		} else {
			LOG_WRN("Not able to allocate UART receive buffer");
		}

		break;

	case UART_RX_BUF_RELEASED:
		LOG_DBG("UART_RX_BUF_RELEASED");
		buf = CONTAINER_OF(evt->data.rx_buf.buf, struct uart_data_t,
				   data[0]);

		if (buf->len > 0) {
			k_fifo_put(&fifo_uart_rx_data, buf);
		} else {
			k_free(buf);
		}

		break;

	case UART_TX_ABORTED:
		LOG_DBG("UART_TX_ABORTED");
		if (!aborted_buf) {
			aborted_buf = (uint8_t *)evt->data.tx.buf;
		}

		aborted_len += evt->data.tx.len;
		buf = CONTAINER_OF((void *)aborted_buf, struct uart_data_t,
				   data);

		uart_tx(uart, &buf->data[aborted_len],
			buf->len - aborted_len, SYS_FOREVER_MS);

		break;

	default:
		break;
	}
}

static void uart_work_handler(struct k_work *item)
{
	struct uart_data_t *buf;

	buf = k_malloc(sizeof(*buf));
	if (buf) {
		buf->len = 0;
	} else {
		LOG_WRN("Not able to allocate UART receive buffer");
		k_work_reschedule(&uart_work, UART_WAIT_FOR_BUF_DELAY);
		return;
	}

	uart_rx_enable(uart, buf->data, sizeof(buf->data), UART_WAIT_FOR_RX);
}

static bool uart_test_async_api(const struct device *dev)
{
	const struct uart_driver_api *api =
			(const struct uart_driver_api *)dev->api;

	return (api->callback_set != NULL);
}

/* Unused with CONFIG_BLUECONNECT (the shell owns the UART). */
static int __maybe_unused uart_init(void)
{
	int err;
	int pos;
	struct uart_data_t *rx;
	struct uart_data_t *tx;

	if (!device_is_ready(uart)) {
		return -ENODEV;
	}

	rx = k_malloc(sizeof(*rx));
	if (rx) {
		rx->len = 0;
	} else {
		return -ENOMEM;
	}

	k_work_init_delayable(&uart_work, uart_work_handler);


	if (IS_ENABLED(CONFIG_UART_ASYNC_ADAPTER) && !uart_test_async_api(uart)) {
		/* Implement API adapter */
		uart_async_adapter_init(async_adapter, uart);
		uart = async_adapter;
	}

	err = uart_callback_set(uart, uart_cb, NULL);
	if (err) {
		k_free(rx);
		LOG_ERR("Cannot initialize UART callback");
		return err;
	}

	if (IS_ENABLED(CONFIG_UART_LINE_CTRL)) {
		LOG_INF("Wait for DTR");
		while (true) {
			uint32_t dtr = 0;

			uart_line_ctrl_get(uart, UART_LINE_CTRL_DTR, &dtr);
			if (dtr) {
				break;
			}
			/* Give CPU resources to low priority threads. */
			k_sleep(K_MSEC(100));
		}
		LOG_INF("DTR set");
		err = uart_line_ctrl_set(uart, UART_LINE_CTRL_DCD, 1);
		if (err) {
			LOG_WRN("Failed to set DCD, ret code %d", err);
		}
		err = uart_line_ctrl_set(uart, UART_LINE_CTRL_DSR, 1);
		if (err) {
			LOG_WRN("Failed to set DSR, ret code %d", err);
		}
	}

	tx = k_malloc(sizeof(*tx));

	if (tx) {
		pos = snprintf(tx->data, sizeof(tx->data),
			       "Starting Nordic UART service sample\r\n");

		if ((pos < 0) || (pos >= sizeof(tx->data))) {
			k_free(rx);
			k_free(tx);
			LOG_ERR("snprintf returned %d", pos);
			return -ENOMEM;
		}

		tx->len = pos;
	} else {
		k_free(rx);
		return -ENOMEM;
	}

	err = uart_tx(uart, tx->data, tx->len, SYS_FOREVER_MS);
	if (err) {
		k_free(rx);
		k_free(tx);
		LOG_ERR("Cannot display welcome message (err: %d)", err);
		return err;
	}

	err = uart_rx_enable(uart, rx->data, sizeof(rx->data), UART_WAIT_FOR_RX);
	if (err) {
		LOG_ERR("Cannot enable uart reception (err: %d)", err);
		/* Free the rx buffer only because the tx buffer will be handled in the callback */
		k_free(rx);
	}

	return err;
}

#ifdef CONFIG_BLUECONNECT
/* Legacy PDUs through the extended advertising API, which reports address
 * rotation (rpa_expired). Deleting and recreating the set gives a new address
 * on demand.
 */
static void adv_work_handler(struct k_work *work)
{
	int err;

	ARG_UNUSED(work);

	if (adv_set && atomic_set(&adv_readdress, 0)) {
		(void)bt_le_ext_adv_stop(adv_set);
		err = bt_le_ext_adv_delete(adv_set);
		if (err) {
			LOG_ERR("Advertising set delete failed (err %d)", err);
			return;
		}
		adv_set = NULL;
	}

	if (!adv_set) {
		/* The interval in units of 0.625 ms, rounded down. */
		uint32_t interval = (uint32_t)device_adv_interval_ms * 8 / 5;

		atomic_set(&adv_readdress, 0);
		err = bt_le_ext_adv_create(
			BT_LE_ADV_PARAM(BT_LE_ADV_OPT_CONN, interval, interval, NULL), &adv_cb,
			&adv_set);
		if (err) {
			LOG_ERR("Advertising set create failed (err %d)", err);
			return;
		}
		adv_refresh_data();
	}

	if (current_conn) {
		/* Starts when the connection object is recycled. */
		return;
	}

	err = bt_le_ext_adv_start(adv_set, BT_LE_EXT_ADV_START_DEFAULT);
	if (err && err != -EALREADY) {
		LOG_ERR("Advertising failed to start (err %d)", err);
		return;
	}

	LOG_INF("Advertising (status 0x%02x, %s)", adv_msd[ADV_MSD_STATUS],
		device_registration_mode() ? "named" : "anonymous");
}
#else
static void adv_work_handler(struct k_work *work)
{
	int err = bt_le_adv_start(BT_LE_ADV_CONN_FAST_2, ad, ARRAY_SIZE(ad), sd, ARRAY_SIZE(sd));

	if (err) {
		LOG_ERR("Advertising failed to start (err %d)", err);
		return;
	}

	LOG_INF("Advertising successfully started");
}
#endif

static K_WORK_DEFINE(adv_work, adv_work_handler);

static void advertising_start(void)
{
	if (atomic_get(&adv_allowed)) {
		k_work_submit(&adv_work);
	}
}

/* The connection LED is on while a central is connected. On a kit with two
 * LEDs the registration UI writes this LED at times, and it is then left as it is.
 */
static void con_led_write(void)
{
#ifdef CONFIG_BLUECONNECT
	if (atomic_get(&leds_suspended) & BIT(CON_STATUS_LED)) {
		return;
	}
#endif
	dk_set_led(CON_STATUS_LED, current_conn != NULL);
}

static void connected(struct bt_conn *conn, uint8_t err)
{
	char addr[BT_ADDR_LE_STR_LEN];

	if (err) {
		LOG_ERR("Connection failed, err 0x%02x %s", err, bt_hci_err_to_str(err));
		return;
	}

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));
	LOG_INF("Connected %s", addr);

	current_conn = bt_conn_ref(conn);

	con_led_write();

#ifdef CONFIG_BLUECONNECT
	gatt_service_connected();
#endif
}

static void disconnected(struct bt_conn *conn, uint8_t reason)
{
	char addr[BT_ADDR_LE_STR_LEN];

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));

	LOG_INF("Disconnected: %s, reason 0x%02x %s", addr, reason, bt_hci_err_to_str(reason));

	if (auth_conn) {
		bt_conn_unref(auth_conn);
		auth_conn = NULL;
	}

	if (current_conn) {
		bt_conn_unref(current_conn);
		current_conn = NULL;
		con_led_write();
	}

#ifdef CONFIG_BLUECONNECT
	gatt_service_reset();
#endif
}

static void recycled_cb(void)
{
	LOG_INF("Connection object available from previous conn. Disconnect is complete!");
	advertising_start();
}

#ifdef CONFIG_BT_NUS_SECURITY_ENABLED
static void security_changed(struct bt_conn *conn, bt_security_t level,
			     enum bt_security_err err)
{
	char addr[BT_ADDR_LE_STR_LEN];

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));

	if (!err) {
		LOG_INF("Security changed: %s level %u", addr, level);
	} else {
		LOG_WRN("Security failed: %s level %u err %d %s", addr, level, err,
			bt_security_err_to_str(err));
	}
}
#endif

BT_CONN_CB_DEFINE(conn_callbacks) = {
	.connected        = connected,
	.disconnected     = disconnected,
	.recycled         = recycled_cb,
#ifdef CONFIG_BT_NUS_SECURITY_ENABLED
	.security_changed = security_changed,
#endif
};

#if defined(CONFIG_BT_NUS_SECURITY_ENABLED)
static void auth_passkey_display(struct bt_conn *conn, unsigned int passkey)
{
	char addr[BT_ADDR_LE_STR_LEN];

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));

	LOG_INF("Passkey for %s: %06u", addr, passkey);
}

static void auth_passkey_confirm(struct bt_conn *conn, unsigned int passkey)
{
	char addr[BT_ADDR_LE_STR_LEN];

	auth_conn = bt_conn_ref(conn);

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));

	LOG_INF("Passkey for %s: %06u", addr, passkey);

	LOG_INF("Press the first button to confirm, the second button to reject.");
}


static void auth_cancel(struct bt_conn *conn)
{
	char addr[BT_ADDR_LE_STR_LEN];

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));

	LOG_INF("Pairing cancelled: %s", addr);
}


static void pairing_complete(struct bt_conn *conn, bool bonded)
{
	char addr[BT_ADDR_LE_STR_LEN];

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));

	LOG_INF("Pairing completed: %s, bonded: %d", addr, bonded);
}


static void pairing_failed(struct bt_conn *conn, enum bt_security_err reason)
{
	char addr[BT_ADDR_LE_STR_LEN];

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));

	LOG_INF("Pairing failed conn: %s, reason %d %s", addr, reason,
		bt_security_err_to_str(reason));
}

static struct bt_conn_auth_cb conn_auth_callbacks = {
	.passkey_display = auth_passkey_display,
	.passkey_confirm = auth_passkey_confirm,
	.cancel = auth_cancel,
};

static struct bt_conn_auth_info_cb conn_auth_info_callbacks = {
	.pairing_complete = pairing_complete,
	.pairing_failed = pairing_failed
};
#elif defined(CONFIG_BLUECONNECT)
/* SMP is compiled in only because Zephyr's privacy feature needs it. Every
 * pairing request is refused, so no bond is made.
 */
static enum bt_security_err pairing_refused(struct bt_conn *conn,
					    const struct bt_conn_pairing_feat *const feat)
{
	ARG_UNUSED(conn);
	ARG_UNUSED(feat);

	LOG_WRN("SMP pairing request refused");
	return BT_SECURITY_ERR_PAIR_NOT_ALLOWED;
}

static struct bt_conn_auth_cb conn_auth_callbacks = {
	.pairing_accept = pairing_refused,
};
#else
static struct bt_conn_auth_cb conn_auth_callbacks;
static struct bt_conn_auth_info_cb conn_auth_info_callbacks;
#endif

#ifndef CONFIG_BLUECONNECT
static void bt_receive_cb(struct bt_conn *conn, const uint8_t *const data,
			  uint16_t len)
{
	int err;
	char addr[BT_ADDR_LE_STR_LEN] = {0};

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, ARRAY_SIZE(addr));

	LOG_INF("Received data from: %s", addr);

	for (uint16_t pos = 0; pos != len;) {
		struct uart_data_t *tx = k_malloc(sizeof(*tx));

		if (!tx) {
			LOG_WRN("Not able to allocate UART send data buffer");
			return;
		}

		/* Keep the last byte of TX buffer for potential LF char. */
		size_t tx_data_size = sizeof(tx->data) - 1;

		if ((len - pos) > tx_data_size) {
			tx->len = tx_data_size;
		} else {
			tx->len = (len - pos);
		}

		memcpy(tx->data, &data[pos], tx->len);

		pos += tx->len;

		/* Append the LF character when the CR character triggered
		 * transmission from the peer.
		 */
		if ((pos == len) && (data[len - 1] == '\r')) {
			tx->data[tx->len] = '\n';
			tx->len++;
		}

		err = uart_tx(uart, tx->data, tx->len, SYS_FOREVER_MS);
		if (err) {
			k_fifo_put(&fifo_uart_tx_data, tx);
		}
	}
}

static struct bt_nus_cb nus_cb = {
	.received = bt_receive_cb,
};
#endif /* !CONFIG_BLUECONNECT */

void error(void)
{
	dk_set_leds_state(DK_ALL_LEDS_MSK, DK_NO_LEDS_MSK);

	while (true) {
		/* Spin for ever */
		k_sleep(K_MSEC(1000));
	}
}

#ifdef CONFIG_BT_NUS_SECURITY_ENABLED
static void num_comp_reply(bool accept)
{
	if (accept) {
		bt_conn_auth_passkey_confirm(auth_conn);
		LOG_INF("Numeric Match, conn %p", (void *)auth_conn);
	} else {
		bt_conn_auth_cancel(auth_conn);
		LOG_INF("Numeric Reject, conn %p", (void *)auth_conn);
	}

	bt_conn_unref(auth_conn);
	auth_conn = NULL;
}

void button_changed(uint32_t button_state, uint32_t has_changed)
{
	uint32_t buttons = button_state & has_changed;

	if (auth_conn) {
		if (buttons & KEY_PASSKEY_ACCEPT) {
			num_comp_reply(true);
		}

		if (buttons & KEY_PASSKEY_REJECT) {
			num_comp_reply(false);
		}
	}
}
#endif /* CONFIG_BT_NUS_SECURITY_ENABLED */

static void configure_gpio(void)
{
	int err;

#ifdef CONFIG_BT_NUS_SECURITY_ENABLED
	err = dk_buttons_init(button_changed);
	if (err) {
		LOG_ERR("Cannot init buttons (err: %d)", err);
	}
#endif /* CONFIG_BT_NUS_SECURITY_ENABLED */

	err = dk_leds_init();
	if (err) {
		LOG_ERR("Cannot init LEDs (err: %d)", err);
	}
}

int main(void)
{
	int blink_status = 0;
	int err = 0;

	configure_gpio();

#ifndef CONFIG_BLUECONNECT
	/* With CONFIG_BLUECONNECT the UART belongs to the shell. The NUS bridge is
	 * stock mode only.
	 */
	err = uart_init();
	if (err) {
		error();
	}
#endif

#ifdef CONFIG_BT_NUS_SECURITY_ENABLED
	err = bt_conn_auth_cb_register(&conn_auth_callbacks);
	if (err) {
		LOG_ERR("Failed to register authorization callbacks. (err: %d)", err);
		return 0;
	}

	err = bt_conn_auth_info_cb_register(&conn_auth_info_callbacks);
	if (err) {
		LOG_ERR("Failed to register authorization info callbacks. (err: %d)", err);
		return 0;
	}
#elif defined(CONFIG_BLUECONNECT)
	err = bt_conn_auth_cb_register(&conn_auth_callbacks);
	if (err) {
		LOG_ERR("Failed to register the pairing refusal. (err: %d)", err);
		return 0;
	}
#endif

	err = bt_enable(NULL);
	if (err) {
		error();
	}

	LOG_INF("Bluetooth initialized");

	k_sem_give(&ble_init_ok);

	if (IS_ENABLED(CONFIG_SETTINGS)) {
		settings_load();
	}
	atomic_set(&adv_allowed, 1);

#ifdef CONFIG_BLUECONNECT
	/* settings_load() has restored the serial number, if one was stored.
	 * It is drawn once and persisted, so it survives power cycles.
	 */
	if (!have_serial_number) {
		device_serial_number = sys_rand32_get() % 10000;
		have_serial_number = true;
		(void)settings_save_one("bcd/serial", &device_serial_number,
					sizeof(device_serial_number));
	}
	LOG_INF("Serial number %04u", device_serial_number);

	/* settings_load() has restored the app's persisted credentials, if any. */
	gatt_service_init();
	link_app_init();
#endif

#ifndef CONFIG_BLUECONNECT
	err = bt_nus_init(&nus_cb);
	if (err) {
		LOG_ERR("Failed to initialize UART service (err: %d)", err);
		return 0;
	}
#endif

	advertising_start();

	for (;;) {
#ifdef CONFIG_BLUECONNECT
		/* The status LED flashes while a button press keeps the device
		 * in registration mode. Otherwise it is off.
		 * Neither is written while the registration UI has the LED
		 * suspended. Each pass also writes the connection LED, so that
		 * both LEDs show their own state again after
		 * device_leds_resume().
		 */
		bool run_led_free = !(atomic_get(&leds_suspended) & BIT(RUN_STATUS_LED));

		con_led_write();
		if (atomic_get(&adv_registration_mode)) {
			blink_status++;
			if (run_led_free) {
				dk_set_led(RUN_STATUS_LED, blink_status % 2);
			}
			k_sleep(K_MSEC(RUN_LED_BLINK_INTERVAL / 4));
		} else {
			blink_status = 0;
			if (run_led_free) {
				dk_set_led(RUN_STATUS_LED, false);
			}
			k_sleep(K_MSEC(50));
		}
#else
		dk_set_led(RUN_STATUS_LED, (++blink_status) % 2);
		k_sleep(K_MSEC(RUN_LED_BLINK_INTERVAL));
#endif
	}
}

void ble_write_thread(void)
{
	/* Don't go any further until BLE is initialized */
	k_sem_take(&ble_init_ok, K_FOREVER);
	struct uart_data_t nus_data = {
		.len = 0,
	};

	for (;;) {
		/* Wait indefinitely for data to be sent over bluetooth */
		struct uart_data_t *buf = k_fifo_get(&fifo_uart_rx_data,
						     K_FOREVER);

		int plen = MIN(sizeof(nus_data.data) - nus_data.len, buf->len);
		int loc = 0;

		while (plen > 0) {
			memcpy(&nus_data.data[nus_data.len], &buf->data[loc], plen);
			nus_data.len += plen;
			loc += plen;

			if (nus_data.len >= sizeof(nus_data.data) ||
			   (nus_data.data[nus_data.len - 1] == '\n') ||
			   (nus_data.data[nus_data.len - 1] == '\r')) {
#ifndef CONFIG_BLUECONNECT
				if (bt_nus_send(NULL, nus_data.data, nus_data.len)) {
					LOG_WRN("Failed to send data over BLE connection");
				}
#endif
				nus_data.len = 0;
			}

			plen = MIN(sizeof(nus_data.data), buf->len - loc);
		}

		k_free(buf);
	}
}

K_THREAD_DEFINE(ble_write_thread_id, STACKSIZE, ble_write_thread, NULL, NULL,
		NULL, PRIORITY, 0, 0);
