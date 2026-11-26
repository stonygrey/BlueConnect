<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# BlueConnect

A test bed for BLE link authentication: firmware for a Nordic
development kit, and five client apps that connect to it over a Noise
session. Start with [README.md](README.md).

## Layout

| Path | Contents |
|---|---|
| `firmware/noise`, `firmware/common` | Zephyr firmware (nRF Connect SDK v3.4.0) |
| `clients/{maui,swift,kotlin,flutter,react-native}` | The five clients, each a protocol library and an app |
| `proto/verdigris.proto` | The command protocol |
| `lib/` | Build, flash, and device scripts |
| `tools/Provision` | The .NET tool behind `lib/device` |
| `documents/` | Design and build documents |

## Commands

```bash
lib/flash-firmware                 # build and flash the attached kit
lib/device info                    # read the kit's state over USB
lib/gen-proto --check              # fail if generated protobuf code is stale
lib/set-version 2.1.0              # write one version to the five client apps

dotnet test tests/BlueConnect.Core.Tests
(cd clients/swift/BlueConnect && swift test)
(cd clients/kotlin && ./gradlew :blueconnect:test)
(cd clients/flutter/blueconnect && flutter test)
(cd clients/react-native/blueconnect && npx jest)
```

Client builds are in [documents/clients.md](documents/clients.md).

## Rules

- A protocol change applies to the firmware and all five clients. Keep
  them in step, and run each client's tests.
- Write each client in its own platform's idiom. Native client code does
  not refer to another client.
- After editing `proto/verdigris.proto`, run `lib/gen-proto` and commit
  the generated code.
- Pin dependency versions exactly.
- Never commit `lib/noise-ca.key`, `lib/firmware-signing.key`, a
  `*.local.*` signing file, or a provisioning QR. Each of them is a
  credential.
- `lib/device clear` and `lib/device wipe` destroy pairings and keys on
  the kit. Ask before running either.
- Keep documents short. State the design and the commands, and leave UI
  and implementation detail to the code.
- New source files start with the copyright and SPDX header used in the
  file next to them.
