/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

#include "registration_ui.h"
#include "gatt_service.h"

#include <string.h>

#include <zephyr/kernel.h>
#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/logging/log.h>
#include <zephyr/shell/shell.h>

#include <dk_buttons_and_leds.h>

LOG_MODULE_REGISTER(registration_ui);

#define UNREGISTER_HOLD_MS 5000
#define WIPE_HOLD_MS 5000

/* dk_buttons_and_leds numbers the children of the devicetree buttons node in
 * order. The first button confirms a low registration and the second a high one on
 * every kit, because the nRF7002 DK has only two buttons.
 */
#define REGISTRATION_BTN_LO_MSK DK_BTN1_MSK
#define REGISTRATION_BTN_HI_MSK DK_BTN2_MSK

/* A kit with four LEDs shows the registration tier on the third and the fourth. The
 * nRF7002 DK has two LEDs, and app_main.c writes both: the status LED is beside
 * the first button and the connection LED beside the second. On that kit this
 * file writes the same two LEDs, and app_main.c does not write an LED between
 * device_leds_suspend() and device_leds_resume().
 */
#if DT_CHILD_NUM(DT_PATH(leds)) >= 4
#define REGISTRATION_LED_LO DK_LED3
#define REGISTRATION_LED_HI DK_LED4
#define REGISTRATION_LEDS_SHARED 0
#else
#define REGISTRATION_LED_LO DK_LED1
#define REGISTRATION_LED_HI DK_LED2
#define REGISTRATION_LEDS_SHARED 1
#endif

static int64_t button_down_at;
static bool chord_armed;
/* The low button went down with no registration window armed. */
static bool lo_down_idle;

static void registration_leds_suspend(uint32_t leds)
{
	if (REGISTRATION_LEDS_SHARED) {
		device_leds_suspend(leds);
	}
}

static void registration_leds_resume(uint32_t leds)
{
	if (REGISTRATION_LEDS_SHARED) {
		device_leds_resume(leds);
	}
}

static void registration_leds_set(uint32_t leds, bool on)
{
	dk_set_leds_state(on ? leds : DK_NO_LEDS_MSK, on ? DK_NO_LEDS_MSK : leds);
}

/* The clear and wipe signals. The LEDs in flash_leds go on and off
 * flash_count times, one step every flash_step_ms. On a kit that shares its
 * LEDs the sequence starts with one step off, so that a flash is visible on the
 * connection LED while a client is connected.
 */
#define FLASH_LEAD_STEPS REGISTRATION_LEDS_SHARED
#define CLEAR_FLASH_MS 500
#define WIPE_FLASHES 3
#define WIPE_FLASH_MS 150

static uint32_t flash_leds;
static int flash_count;
static int flash_step;

static void flash_tick(struct k_timer *timer)
{
	int step = flash_step - FLASH_LEAD_STEPS;

	if (step >= 2 * flash_count) {
		k_timer_stop(timer);
		registration_leds_set(flash_leds, false);
		registration_leds_resume(flash_leds);
		flash_leds = 0;
		return;
	}

	registration_leds_set(flash_leds, step >= 0 && (step % 2) == 0);
	flash_step++;
}

static K_TIMER_DEFINE(flash_timer, flash_tick, NULL);

static void flash_cancel(void)
{
	k_timer_stop(&flash_timer);
	if (flash_leds) {
		registration_leds_set(flash_leds, false);
		registration_leds_resume(flash_leds);
		flash_leds = 0;
	}
}

static void flash_start(uint32_t leds, int count, int step_ms)
{
	flash_cancel();
	flash_leds = leds;
	flash_count = count;
	flash_step = 0;
	registration_leds_suspend(leds);
	k_timer_start(&flash_timer, K_NO_WAIT, K_MSEC(step_ms));
}

/* The LED of the tier whose button the open registration window waits for. */
static int window_led;

void registration_ui_window_begin(enum link_privilege privilege)
{
	flash_cancel();
	window_led = privilege == LINK_PRIV_HIGH ? REGISTRATION_LED_HI : REGISTRATION_LED_LO;
	registration_leds_suspend(BIT(window_led));
	dk_set_led(window_led, false);
}

/* Called every 250 ms while the window is open. The low LED goes on and off
 * once a second and the high LED twice.
 */
void registration_ui_window_tick(int slice, bool high)
{
	dk_set_led(window_led, high ? (slice % 2) == 0 : (slice % 4) < 2);
}

void registration_ui_window_end(void)
{
	dk_set_led(window_led, false);
	registration_leds_resume(BIT(window_led));
}

/* Both slots were cleared: the high LED goes on once for 500 ms. */
void registration_ui_unregister_ack(void)
{
	flash_start(BIT(REGISTRATION_LED_HI), 1, CLEAR_FLASH_MS);
}

/* Factory wipe: clears the pins, the locks, and the device identity, and
 * generates a new identity at once. Every printed QR and every phone's pin is
 * then void.
 */
static void factory_wipe(void)
{
	link_unregister();
	link_clear_ca_root();
	(void)link_keygen(true);
	/* The wipe signal: both registration LEDs flash together three times. */
	flash_start(BIT(REGISTRATION_LED_LO) | BIT(REGISTRATION_LED_HI), WIPE_FLASHES, WIPE_FLASH_MS);
}

static void wipe_fire(struct k_work *work)
{
	ARG_UNUSED(work);
	factory_wipe();
}

static K_WORK_DELAYABLE_DEFINE(wipe_work, wipe_fire);

static void button_changed(uint32_t button_state, uint32_t has_changed)
{
	enum link_privilege needed = link_armed();
	uint32_t chord = REGISTRATION_BTN_LO_MSK | REGISTRATION_BTN_HI_MSK;

	/* The first and second buttons held together for 5 s, with no window
	 * armed, start the factory wipe while still held. The LED flashes
	 * show that the buttons can be released. Releasing early cancels. The
	 * release of either button after the two were down is ignored.
	 */
	if ((button_state & chord) == chord) {
		if (needed == LINK_PRIV_NONE && !chord_armed) {
			chord_armed = true;
			k_work_schedule(&wipe_work, K_MSEC(WIPE_HOLD_MS));
		}
		button_down_at = 0;
		lo_down_idle = false;
		return;
	}
	if (chord_armed) {
		chord_armed = false;
		k_work_cancel_delayable(&wipe_work);
		return; /* ignore the chord's release */
	}

	/* A registration button does one of two things. While a Register request is
	 * waiting, the press answers it. Otherwise a short press starts registration
	 * mode and confirms the request when it comes. Registration mode starts on
	 * the release, because holding the same buttons means unregister or wipe.
	 */
	if (has_changed & REGISTRATION_BTN_LO_MSK) {
		if (button_state & REGISTRATION_BTN_LO_MSK) {
			if (needed != LINK_PRIV_NONE) {
				lo_down_idle = false;
				link_confirm(LINK_PRIV_LOW);
			} else {
				lo_down_idle = true;
			}
		} else if (lo_down_idle) {
			lo_down_idle = false;
			if (needed == LINK_PRIV_NONE) {
				link_confirm_early(LINK_PRIV_LOW);
				device_set_registration_mode(true);
			}
		}
	}

	if (has_changed & REGISTRATION_BTN_HI_MSK) {
		if (button_state & REGISTRATION_BTN_HI_MSK) {
			if (needed != LINK_PRIV_NONE) {
				/* This press answers the open registration window.
				 * Its release is not counted as an unregister hold.
				 */
				button_down_at = 0;
				link_confirm(LINK_PRIV_HIGH);
			} else {
				button_down_at = k_uptime_get();
			}
		} else if (needed == LINK_PRIV_NONE && button_down_at &&
			   (k_uptime_get() - button_down_at) >= UNREGISTER_HOLD_MS) {
			link_unregister();
			registration_ui_unregister_ack();
			button_down_at = 0;
		} else {
			if (needed == LINK_PRIV_NONE && button_down_at) {
				link_confirm_early(LINK_PRIV_HIGH);
				device_set_registration_mode(true);
			}
			button_down_at = 0;
		}
	}
}

void registration_ui_init(void)
{
	dk_buttons_init(button_changed);
}

static void hex_line(const struct shell *sh, const char *label, const uint8_t *data, size_t len)
{
	static char hex[2 * LINK_KEY_LEN + 1];

	for (size_t i = 0; i < len && i < LINK_KEY_LEN; i++) {
		snprintk(&hex[2 * i], 3, "%02X", data[i]);
	}
	shell_print(sh, "%s%s", label, hex);
}

static const char *provenance_label(enum link_privilege tier)
{
	switch (link_slot_provenance(tier)) {
	case LINK_PROV_USB:
		return " (usb)";
	case LINK_PROV_ENROLLED:
		return " (enrolled)";
	default:
		return "";
	}
}

static int cmd_bc_info(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	const uint8_t *pub = link_static_public();
	const uint8_t *lo = link_pin(LINK_PRIV_LOW);
	const uint8_t *hi = link_pin(LINK_PRIV_HIGH);
	const uint8_t *en = link_pin(LINK_PRIV_ENROLL);

	shell_print(sh, "serial: %04u", device_serial_number_get());
	shell_print(sh, "registration mode: %s", device_registration_mode() ? "on" : "off");
	shell_print(sh, "identity: %s", link_has_identity() ? "present" : "missing");
	if (pub) {
		hex_line(sh, "pub: ", pub, LINK_KEY_LEN);
	}
	shell_print(sh, "registered: %s", link_is_registered() ? "yes" : "no");
	shell_print(sh, "low slot: %s%s", lo ? "pinned" : "empty",
		    provenance_label(LINK_PRIV_LOW));
	if (lo) {
		hex_line(sh, "  pin: ", lo, LINK_KEY_LEN);
	}
	shell_print(sh, "high slot: %s%s", hi ? "pinned" : "empty",
		    provenance_label(LINK_PRIV_HIGH));
	if (hi) {
		hex_line(sh, "  pin: ", hi, LINK_KEY_LEN);
	}
	shell_print(sh, "enrollment key: %s", en ? "pinned (usb)" : "empty");
	if (en) {
		hex_line(sh, "  key: ", en, LINK_KEY_LEN);
	}
	shell_print(sh, "ca root: %s", link_has_ca_root() ? "loaded" : "empty");
	if (link_has_ca_root()) {
		hex_line(sh, "  root: ", link_ca_root(), LINK_KEY_LEN);
	}
	if (link_session_active()) {
		shell_print(sh, "session: secure%s",
			    link_session_endorsed() ? " (endorsed)" : "");
	} else {
		shell_print(sh, "session: none");
	}
	return 0;
}

static enum link_privilege parse_tier(const char *arg)
{
	if (strcmp(arg, "lo") == 0 || strcmp(arg, "low") == 0) {
		return LINK_PRIV_LOW;
	}
	if (strcmp(arg, "hi") == 0 || strcmp(arg, "high") == 0) {
		return LINK_PRIV_HIGH;
	}
	if (strcmp(arg, "en") == 0 || strcmp(arg, "enroll") == 0) {
		return LINK_PRIV_ENROLL;
	}
	return LINK_PRIV_NONE;
}

static int cmd_bc_clear(const struct shell *sh, size_t argc, char **argv)
{
	if (argc == 2 && strcmp(argv[1], "all") != 0) {
		enum link_privilege tier = parse_tier(argv[1]);

		if (tier == LINK_PRIV_NONE) {
			shell_error(sh, "usage: bc clear [lo|hi|en|all]");
			return -EINVAL;
		}

		link_clear_slot(tier);
	} else {
		link_unregister();
	}

	shell_print(sh, "cleared");
	return 0;
}

static int cmd_bc_keygen(const struct shell *sh, size_t argc, char **argv)
{
	bool force = argc == 2 && strcmp(argv[1], "force") == 0;

	if (!link_keygen(force)) {
		shell_error(sh, link_has_identity()
			    ? "an identity exists; `bc keygen force` rotates it "
			      "(every pinned phone will fail its pin check)"
			    : "identity generation failed");
		return -EINVAL;
	}

	shell_print(sh, "rotated; read the public key back with `bc cred`");
	return 0;
}

static int cmd_bc_cred(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	const uint8_t *pub = link_static_public();

	if (!pub) {
		shell_error(sh, "no device identity; run `bc keygen`");
		return -ENOENT;
	}

	hex_line(sh, "", pub, LINK_KEY_LEN);
	return 0;
}

static int cmd_bc_confirm(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	enum link_privilege armed = link_armed();

	if (armed == LINK_PRIV_NONE) {
		shell_print(sh, "no registration in progress");
		return 0;
	}

	link_confirm(armed);
	shell_print(sh, "confirmed");
	return 0;
}

static int cmd_bc_set(const struct shell *sh, size_t argc, char **argv)
{
	uint8_t key[LINK_KEY_LEN];
	enum link_privilege tier;
	size_t len = 0;

	if (argc != 3) {
		shell_error(sh, "usage: bc set <lo|hi|en> <hex32>");
		return -EINVAL;
	}

	tier = parse_tier(argv[1]);
	if (tier == LINK_PRIV_NONE) {
		shell_error(sh, "tier must be lo, hi, or en");
		return -EINVAL;
	}

	for (const char *c = argv[2]; *c != '\0'; c++, len++) {
		int hi_n, lo_n;

		if (len >= LINK_KEY_LEN) {
			break;
		}
		hi_n = *c;
		hi_n = hi_n >= '0' && hi_n <= '9' ? hi_n - '0'
		     : hi_n >= 'a' && hi_n <= 'f' ? hi_n - 'a' + 10
		     : hi_n >= 'A' && hi_n <= 'F' ? hi_n - 'A' + 10 : -1;
		c++;
		lo_n = *c;
		lo_n = lo_n >= '0' && lo_n <= '9' ? lo_n - '0'
		     : lo_n >= 'a' && lo_n <= 'f' ? lo_n - 'a' + 10
		     : lo_n >= 'A' && lo_n <= 'F' ? lo_n - 'A' + 10 : -1;
		if (hi_n < 0 || lo_n < 0) {
			shell_error(sh, "expected %u hex characters", 2 * LINK_KEY_LEN);
			return -EINVAL;
		}
		key[len] = (uint8_t)((hi_n << 4) | lo_n);
	}
	if (len != LINK_KEY_LEN || argv[2][2 * LINK_KEY_LEN] != '\0') {
		shell_error(sh, "expected %u hex characters", 2 * LINK_KEY_LEN);
		return -EINVAL;
	}

	if (!link_set_pin(tier, key)) {
		shell_error(sh, "pin rejected");
		return -EINVAL;
	}

	shell_print(sh, "pinned (%s, usb)", argv[1]);
	return 0;
}

static int parse_hex32(const struct shell *sh, const char *hex, uint8_t key[LINK_KEY_LEN])
{
	size_t len = 0;

	for (const char *c = hex; *c != '\0'; c++, len++) {
		int hi_n, lo_n;

		if (len >= LINK_KEY_LEN) {
			break;
		}
		hi_n = *c;
		hi_n = hi_n >= '0' && hi_n <= '9' ? hi_n - '0'
		     : hi_n >= 'a' && hi_n <= 'f' ? hi_n - 'a' + 10
		     : hi_n >= 'A' && hi_n <= 'F' ? hi_n - 'A' + 10 : -1;
		c++;
		lo_n = *c;
		lo_n = lo_n >= '0' && lo_n <= '9' ? lo_n - '0'
		     : lo_n >= 'a' && lo_n <= 'f' ? lo_n - 'a' + 10
		     : lo_n >= 'A' && lo_n <= 'F' ? lo_n - 'A' + 10 : -1;
		if (hi_n < 0 || lo_n < 0) {
			shell_error(sh, "expected %u hex characters", 2 * LINK_KEY_LEN);
			return -EINVAL;
		}
		key[len] = (uint8_t)((hi_n << 4) | lo_n);
	}
	if (len != LINK_KEY_LEN || hex[2 * LINK_KEY_LEN] != '\0') {
		shell_error(sh, "expected %u hex characters", 2 * LINK_KEY_LEN);
		return -EINVAL;
	}

	return 0;
}

static int cmd_bc_ca_root(const struct shell *sh, size_t argc, char **argv)
{
	uint8_t root[LINK_KEY_LEN];

	if (argc == 1) {
		if (!link_has_ca_root()) {
			shell_print(sh, "ca root: empty");
			return 0;
		}

		shell_print(sh, "ca root: loaded");
		hex_line(sh, "", link_ca_root(), LINK_KEY_LEN);
		return 0;
	}

	if (argc == 2 && strcmp(argv[1], "clear") == 0) {
		link_clear_ca_root();
		shell_print(sh, "cleared");
		return 0;
	}

	if (argc != 2) {
		shell_error(sh, "usage: bc ca-root [<hex32>|clear]");
		return -EINVAL;
	}

	if (parse_hex32(sh, argv[1], root) != 0) {
		return -EINVAL;
	}

	if (!link_set_ca_root(root)) {
		shell_error(sh, "root rejected");
		return -EINVAL;
	}

	shell_print(sh, "ca root loaded");
	return 0;
}

static int cmd_bc_registermode(const struct shell *sh, size_t argc, char **argv)
{
	bool on = !(argc == 2 && strcmp(argv[1], "off") == 0);

	device_set_registration_mode(on);
	shell_print(sh, "registration mode %s", device_registration_mode() ? "on" : "off");
	return 0;
}

/* What a short press of a registration button does, for a bench with no hand
 * on the board.
 */
static int cmd_bc_press(const struct shell *sh, size_t argc, char **argv)
{
	bool high = argc == 2 && strcmp(argv[1], "high") == 0;

	if (argc != 2 || (!high && strcmp(argv[1], "low") != 0)) {
		shell_error(sh, "usage: bc press low|high");
		return -EINVAL;
	}

	if (link_armed() != LINK_PRIV_NONE) {
		link_confirm(high ? LINK_PRIV_HIGH : LINK_PRIV_LOW);
		shell_print(sh, "answered the waiting registration");
		return 0;
	}

	link_confirm_early(high ? LINK_PRIV_HIGH : LINK_PRIV_LOW);
	device_set_registration_mode(true);
	shell_print(sh, "registration mode on; the next %s registration is confirmed", high ? "high" : "low");
	return 0;
}

static int cmd_bc_wipe(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	factory_wipe();
	shell_print(sh, "wiped the stored keys; a fresh identity was generated");
	return 0;
}

SHELL_STATIC_SUBCMD_SET_CREATE(bc_cmds,
	SHELL_CMD(info, NULL, "Show link identity and registration state", cmd_bc_info),
	SHELL_CMD(keygen, NULL, "Rotate the device identity: bc keygen [force]", cmd_bc_keygen),
	SHELL_CMD(cred, NULL, "Print the device public key as hex", cmd_bc_cred),
	SHELL_CMD(set, NULL, "Pin a client key over USB (locks the slot): bc set <lo|hi|en> <hex32>",
		  cmd_bc_set),
	SHELL_CMD(confirm, NULL, "Confirm the armed registration (matching button)", cmd_bc_confirm),
	SHELL_CMD(clear, NULL, "Clear pin slot(s) and locks: bc clear [lo|hi|en|all]", cmd_bc_clear),
	SHELL_CMD(ca-root, NULL, "Show/set endorsement CA root: bc ca-root [<hex32>|clear]",
		  cmd_bc_ca_root),
	SHELL_CMD(press, NULL, "Short press of the first (low) or second (high) button: "
		  "bc press low|high",
		  cmd_bc_press),
	SHELL_CMD(registermode, NULL, "Advertise the serial number for 60 s "
		  "(same as a short press of the first or second button): bc registermode [off]", cmd_bc_registermode),
	SHELL_CMD(wipe, NULL, "Factory wipe of the stored keys "
		  "(same as holding the first and second buttons for 5 s)", cmd_bc_wipe),
	SHELL_SUBCMD_SET_END);

SHELL_CMD_REGISTER(bc, &bc_cmds, "BlueConnect link security", NULL);
