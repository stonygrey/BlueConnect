<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# firmware/common: the shared BlueConnect service

These files compile into the firmware image under `firmware/noise/`.
They do not depend on the link implementation.

| File | Concern |
|------|---------|
| `src/segment.c/.h` | GATT segmentation ([ble-framing.md](../../documents/ble-framing.md)). The cap `SEG_MAX_MESSAGE` is an arbitrary implementation value that is not negotiated, so it must equal `SecurePeripheral.MaxFrame` on the host. |
| `src/gatt_service.c/.h` | The GATT service and the link commands of `proto/link.proto`. |
| `src/application.c/.h` | The application commands of `proto/application.proto` and the tier each one needs. A product replaces this file. |
| `src/dfu.c/.h` | The MCUmgr transport ([security.md](../../documents/security.md#firmware-update)). |
| `src/product.h` | The company id and the GATT UUIDs. `lib/generate` writes the file from `lib/product.json`. |
| `src/link_iface.h` | What the link implementation must provide. `firmware/noise/src/link.c` implements it. |
| `src/app_main.c` | The Nordic peripheral_uart chassis (`LicenseRef-Nordic-5-Clause`): advertising from a private address with the status byte and identity tokens, registration mode, and the NUS UART. `firmware/noise/src/main.c` is a small init shim over it. |

The ceremony and provisioning UI (`registration_ui.c`) is under
`firmware/noise/src/`.
