<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# BlueConnect

Firmware for a Nordic development kit, and Zaffre, an engineering app
for the device, written as six clients. Start with
[README.md](README.md).

## Layout

| Path | Contents |
|---|---|
| `firmware/noise`, `firmware/common` | Zephyr firmware (nRF Connect SDK v3.4.0) |
| `clients/{maui,swift,kotlin,flutter,react-native}` | Five clients, each a protocol library and an app |
| `proto/link.proto`, `proto/application.proto` | The link commands, and the product's own commands |
| `lib/product.json` | The product's device name, company id, GATT UUIDs, and model codes |
| `lib/` | Build, flash, and device scripts |
| `tools/Provision` | The .NET tool behind `lib/device` |
| `tools/Zaffre.Cli` | The sixth client: the command-line tool behind `lib/zaffre`, built on the MAUI client's library |
| `documents/` | Design and build documents |

## Commands

```bash
lib/flash-firmware                 # build and flash the attached kit
lib/device info                    # read the kit's state over USB
lib/generate --check               # fail if a generated file is stale
lib/set-version 2.1.0              # write one version to the five apps
lib/zaffre scan                    # the command-line client
lib/check-toolchain                # list the build tools and which are not installed

dotnet test tests/BlueConnect.Core.Tests
dotnet test tests/Zaffre.Core.Tests
(cd clients/swift/BlueConnect && swift test)
(cd clients/kotlin && ./gradlew :blueconnect:test :app:testDebugUnitTest)
(cd clients/flutter/blueconnect && flutter test)
(cd clients/flutter/zaffre_flutter && flutter test)
(cd clients/react-native/blueconnect && npx jest)
(cd clients/react-native/zaffre_rn && npx jest)
```

Client builds are in [documents/clients.md](documents/clients.md).
`lib/zaffre --help` lists the command-line client's commands, and the
JavaScript functions of `lib/zaffre run` are in
[documents/scripting.md](documents/scripting.md). To
adapt the repository to another product, follow
[.claude/skills/adapt/SKILL.md](.claude/skills/adapt/SKILL.md).

## Setup and hardware

Run `lib/check-toolchain` before the first build on a machine. A group
name limits it to one part of the repository (e.g. `lib/check-toolchain
firmware kotlin`), and the script's header lists the groups.

Some steps cannot be completed from a shell. Stop and ask for each one:

- An install that needs `sudo`, an installer window, or an account (e.g.
  the `/opt/nordic` directory, Xcode, Android Studio, J-Link, the Apple
  ID in Xcode's Accounts settings).
- The Apple signing team in a client's `*.local.*` file. Ask which team
  to use, and do not take one from the keychain.
- The choice of kit when more than one is attached. `SNR` selects the
  kit for `lib/flash-firmware` and `lib/provision-signing-key`, and
  `--port` selects it for `lib/device`.
- The Bluetooth permission that macOS requires of the terminal running
  `lib/zaffre`.
- A phone, which must be attached and unlocked for an install or a UI
  test.

The kit completes a registration after a button press. `lib/device
confirm` sends the same confirmation over USB.

## Rules

- A protocol change applies to the firmware and all six clients. Keep
  them in step, and run each client's tests.
- Write each client in its own platform's idiom. Native client code does
  not refer to another client.
- After editing a file in `proto/` or `lib/product.json`, run
  `lib/generate` and commit what it writes. A checkout builds without
  running it.
- `lib/generate` writes the values of `lib/product.json` into
  `firmware/common/src/product.h`, the five `ProductConstants` files,
  and the other files that `lib/product.py` lists. Change a value in
  `lib/product.json` only. `lib/generate` writes over an edit made in
  one of those files, and `lib/generate --check` fails on it.
- `proto/link.proto` uses field numbers 1 to 3 and 100 to 199 of
  `Request` and `Response`. `proto/application.proto` reserves them and
  uses the rest.
- Pin dependency versions exactly.
- Never commit `lib/noise-ca.key`, `lib/firmware-signing.key`, a
  `*.local.*` signing file, or a provisioning QR. Each of them is a
  credential.
- Ask before running a command that removes or replaces a key on the
  kit. `lib/device clear` and `lib/device wipe` remove registrations and
  keys. `lib/device noise-provision` writes over the key in a slot.
  `lib/provision-signing-key` writes the firmware signing key locked,
  and replacing it needs `nrfutil device recover`, which erases the
  chip.
- Keep documents short. State the design and the commands, and leave UI
  and implementation detail to the code.
- New source files start with the copyright and SPDX header used in the
  file next to them.
