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
fails, copy `firmware/noise/build-nrf54l15dk/noise/zephyr/zephyr.hex` onto the
kit's `JLINK` drive from Windows. That method erases the whole chip, so
the registrations and keys are lost. `west flash` keeps them.

## Build and flash

```bash
lib/flash-firmware                    # incremental build, flash, reset
lib/flash-firmware --pristine         # after Kconfig or prj.conf changes
```

The default board is the
[nRF54L15-DK](https://www.digikey.com/en/products/detail/nordic-semiconductor-asa/NRF54L15-DK/25601516)
(`nrf54l15dk/nrf54l15/cpuapp`). `BOARD=nrf52840dk/nrf52840` selects the
nRF52840-DK. `BOARD=nrf7002dk/nrf5340/cpuapp` selects the nRF7002 DK. Its
build has a third image, Nordic's `ipc_radio`, which is the Bluetooth
controller on the nRF5340's network core. The nRF7002 Wi-Fi chip is not
used and is left without power.

Each board has its own build directory, named after the first part of
`BOARD` (e.g. `firmware/noise/build-nrf54l15dk`). `SNR=<serial>` selects a J-Link when more than one is
attached. With `SNR` set, `lib/flash-firmware` stops before it builds if
that kit is not the board `BOARD` names.

## Firmware signing and update

The build has two images: MCUboot, and the firmware signed for it.
`lib/build-firmware`, `lib/build-update-image`, and
`lib/provision-signing-key` each create the Ed25519 signing key
`lib/firmware-signing.key` when it does not exist, and print a line that
says so. The file is a credential and is not committed. Every kit that should accept the same updates
needs firmware signed with the same key.

The nRF54L15 keeps the public half of the key in its Key Management
Unit. Write it once for each kit, before the first flash:

```bash
lib/provision-signing-key
```

The key is written locked. Replacing it needs a full chip erase
(`nrfutil device recover`), which also removes the registrations and keys.
The nRF52840 and the nRF5340 need no such step, because their MCUboot
image contains the public key.

`firmware/noise/VERSION` is the version `lib/flash-firmware` writes.
MCUboot installs an update only if its version is higher than the
installed one, so an image to send over the air is built with a version
of its own:

```bash
lib/build-update-image 1.0.1          # prints the path of the image
```

A client sends this image as a firmware update. `lib/flash-firmware`
writes over J-Link and is not subject to the version check, so the same
update image can be sent again after each flash.

## Cryptography

The firmware does all its cryptography through the PSA Crypto API. The
board decides the driver at build time: the nRF54L15 uses its CRACEN
hardware engine, and the nRF52840 uses the Oberon software driver.

## Device tooling

`lib/device` runs over the kit's USB shell, so every command needs the
kit in hand.

| Command | Action |
|---|---|
| `info` | Shows the identity, registration state, and session state. |
| `confirm` | Confirms a waiting registration, as the button does. |
| `registermode` | Advertises the serial number for 60 s. |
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
