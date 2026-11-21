<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# Build & deploy

This document covers the Nordic toolchain, the firmware build, and the
device tooling. The clients have their build steps in
[clients.md](clients.md).

## Nordic firmware toolchain

Install SEGGER J-Link from the "J-Link Software and Documentation Pack"
at <https://www.segger.com/downloads/jlink/>. Flashing goes over the
kit's onboard J-Link USB.

Install nrfutil, then the nRF Connect SDK (v3.4.0). The SDK download is
several gigabytes.

```bash
curl -L https://files.nordicsemi.com/artifactory/swtools/external/nrfutil/executables/aarch64-apple-darwin/nrfutil -o ~/bin/nrfutil
chmod +x ~/bin/nrfutil
nrfutil install sdk-manager device

sudo mkdir -p /opt/nordic && sudo chown "$(whoami)" /opt/nordic
nrfutil sdk-manager install v3.4.0
```

### WSL

The same `lib/` scripts run from WSL (Ubuntu). Keep the SDK on the WSL
filesystem. The scripts use `~/ncs` when `/opt/nordic/ncs` is absent,
and `NCS_ROOT` overrides both.

```bash
mkdir -p ~/bin
curl -L https://files.nordicsemi.com/artifactory/swtools/external/nrfutil/executables/x86_64-unknown-linux-gnu/nrfutil -o ~/bin/nrfutil
chmod +x ~/bin/nrfutil
nrfutil install sdk-manager device
nrfutil sdk-manager config install-dir set ~/ncs
nrfutil sdk-manager install v3.4.0
```

Flashing from WSL needs the kit's J-Link attached with `usbipd`. If that
fails, copy `firmware/noise/build/noise/zephyr/zephyr.hex` onto the
kit's `JLINK` drive from Windows. That method erases the whole chip, so
the pairings and keys are lost. `west flash` keeps them.

## Build and flash

```bash
lib/flash-firmware                    # incremental build, flash, reset
lib/flash-firmware --pristine         # after Kconfig or prj.conf changes
```

The default board is the
[nRF54L15-DK](https://www.digikey.com/en/products/detail/nordic-semiconductor-asa/NRF54L15-DK/25601516)
(`nrf54l15dk/nrf54l15/cpuapp`). `BOARD=nrf52840dk/nrf52840` selects the
nRF52840-DK. Pass `--pristine` when switching kits. `SNR=<serial>`
selects a J-Link when more than one is attached.

## Buttons and LEDs

Numbers in the apps and in these documents follow the nRF54L15-DK
silkscreen. The nRF52840-DK prints the same controls one higher.

| Control | Action |
|---|---|
| Button 2, short press | Confirms a low pairing and starts pairing mode for 60 s. |
| Button 3, short press | Confirms a high pairing and starts pairing mode for 60 s. |
| Button 3, held 5 s | Clears both slots. |
| Buttons 2 and 3, held 5 s | Factory wipe. LED2 and LED3 flash three times. |
| LED0 | Flashes while pairing mode lasts. |

## Cryptography

The firmware does all its cryptography through the PSA Crypto API. The
board decides the driver at build time: the nRF54L15 uses its CRACEN
hardware engine, and the nRF52840 uses the Oberon software driver.

## Device tooling

`lib/device` runs over the kit's USB shell, so every command needs the
kit in hand.

| Command | Action |
|---|---|
| `info` | Shows the identity, pairing state, and session state. |
| `confirm` | Confirms a waiting pairing, as the button does. |
| `pairmode` | Advertises the serial number for 60 s. |
| `clear` | Clears the pin slots. |
| `wipe` | Factory wipe. |
| `noise-provision low\|high` | Provisions and locks a slot and prints the credential QR. |
| `noise-provision enroll --out kit.svg` | Writes an enrollment key and prints the kit QR. |
| `noise-ca-gen` | Creates the endorsement CA, once. |
| `noise-ca-root` | Writes the CA root to the device. |
| `noise-ca-sign <pubkey hex>` | Signs a client's public key. |
| `self-test` | Checks the handshake, pinning, and tamper rejection in loopback. Needs no hardware. |

[security.md](security.md) explains provisioning,
enrollment, and endorsement.
