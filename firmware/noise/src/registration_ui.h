/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* The first button confirms a low registration and the second a high one, on every
 * kit. Holding the second button for 5 s clears both slots, and holding both
 * for 5 s is the factory wipe. The `bc` shell commands do the same over USB.
 *
 * A kit with four LEDs shows the low tier on its third LED and the high tier
 * on its fourth. A kit with two LEDs shows the low tier on the first and the
 * high tier on the second, in place of what app_main.c shows on them.
 */
#ifndef REGISTRATION_UI_H_
#define REGISTRATION_UI_H_

#include "link.h"

void registration_ui_init(void);
void registration_ui_window_begin(enum link_privilege privilege);
void registration_ui_window_tick(int slice, bool high);
void registration_ui_window_end(void);
void registration_ui_unregister_ack(void);

#endif /* REGISTRATION_UI_H_ */
