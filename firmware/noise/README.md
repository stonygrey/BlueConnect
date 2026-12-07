<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# Noise firmware

The firmware image of the device. It runs Noise XX for the ceremony and
IK once both keys are pinned. The files that do not depend on the link
come from `firmware/common/`.

| File | Concern | Host counterpart |
|------|---------|------------------|
| `../common/src/segment.c` | GATT segmentation | `Core/SegmentLink.cs` |
| `src/link.c` | Noise responder: handshake, pin slots, registration window, sealed transport, and the advertised identity tokens | `Secure/Links.cs` + [Torann](https://www.nuget.org/packages/Torann); `Secure/AdvertisingIdentity.cs` |
| `../common/src/gatt_service.c` | The GATT service and the link commands | `Link/SecurePeripheral.cs` |
| `../common/src/application.c` | The application commands, which a product replaces | `ApplicationCommands.cs` |
| `src/registration_ui.c` | LEDs, buttons, and the `bc` shell | registration card UI |
| `../common/src/app_main.c` | Nordic peripheral_uart chassis (`LicenseRef-Nordic-5-Clause`) | none |
| `src/main.c` | App-init shim over the shared chassis | none |

`link.c` is the one hand-written protocol state machine in this image.
Every primitive it calls (X25519, AES-256-GCM, SHA-256, HMAC, and
Ed25519 verify) goes through PSA Crypto, with entropy from the SoC's
TRNG.

CMake copies `proto/link.proto` and `proto/application.proto` into
`src/` at configure time, and those copies are build artifacts. Build
and flash with `lib/flash-firmware`. The protocol is in
[security.md](../../documents/security.md), and the toolchain is in
[build-deploy.md](../../documents/build-deploy.md).
