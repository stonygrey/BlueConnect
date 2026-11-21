/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

/* Button 2 and LED2 are low, Button 3 and LED3 are high, in nRF54L15-DK
 * numbering. Holding Button 3 for 5 s unpairs. The `vg` shell commands do the
 * same over USB.
 */
#ifndef PAIRING_UI_H_
#define PAIRING_UI_H_

#include "link.h"

void pairing_ui_init(void);
void pairing_ui_window_begin(enum link_privilege privilege);
void pairing_ui_window_tick(int slice, bool high);
void pairing_ui_window_end(void);
void pairing_ui_unpair_ack(void);

#endif /* PAIRING_UI_H_ */
