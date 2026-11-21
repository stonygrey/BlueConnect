<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# BlueConnect / Zaffre

This repository is an exercise in securing a BLE connection at the application level, optionally without a Bluetooth bond. It contains firmware for a Nordic development kit and a test app that connects to it. The code is not production ready, and it has not been independently audited.

A connection works like this:

- Every connection is encrypted and mutually authenticated with Noise. The clients use [Torann](https://github.com/stonygrey/torann).
- A pairing ceremony fixes who the two ends are. A person confirms it with a button press on the device.
- A paired client finds the device after its [private address](https://www.bluetooth.com/blog/enhancing-device-privacy-and-energy-efficiency-with-bluetooth-randomized-rpa-updates/) changes. No bond is required for that.
- The device pins one client key at low privilege and one at high. It runs a command only when the session's tier allows it.

BLE link-layer encryption is not enabled by default but there's nothing here that prevents its use. A phone does not have to bond with each peripheral to keep track of it across address changes, including peripherals whose advertisements contain no identifying information (e.g. a serial number).

## Test app

The Zaffre test app scans, connects, runs one command, and disconnects. The Noise tab pairs or provisions each tier. The Low and High tabs run commands at that tier.

| Find | Pair | Run |
|:----:|:-----:|:----:|
| ![Find](documents/scan.png) | ![Pair](documents/noise.png) | ![Run](documents/high.png) |

There are five clients:

| Client | Stack | Platforms |
|---|---|---|
| `clients/maui` | C#, .NET MAUI | iOS, Android, Mac Catalyst, Windows |
| `clients/swift` | Swift, SwiftUI | iOS, Mac Catalyst |
| `clients/kotlin` | Kotlin, Jetpack Compose | Android |
| `clients/flutter` | Dart, Flutter | iOS, Android |
| `clients/react-native` | TypeScript, React Native with Expo | iOS, Android |

Each client keeps its protocol code in a platform-independent library, so its tests run without a board.

## Firmware

The firmware (`firmware/noise/`) runs on the [nRF54L15-DK](https://www.digikey.com/en/products/detail/nordic-semiconductor-asa/NRF54L15-DK/25601516) by default. The GATT service, segmentation, and command dispatch are under `firmware/common/`.

- Button 2 confirms a low-privilege pairing and Button 3 a high one.
- A short press of either button also starts pairing mode, in which the device advertises its serial number. The button can be pressed before the app asks or after.
- A tier can instead be provisioned over USB or enrolled from a QR code, with `lib/device noise-provision`.

The commands are defined in `proto/verdigris.proto`.

## Run it

With nRF Connect SDK v3.4.0 and J-Link installed, build and flash the firmware:

```bash
# default board nrf54l15dk/nrf54l15/cpuapp; BOARD=nrf52840dk/nrf52840 for the older kit
lib/flash-firmware
```

Each client needs its own toolchain and signing file ([documents/clients.md](documents/clients.md)). Then build and start one:

```bash
# MAUI, Mac Catalyst. Launch with `open`, not the bundle binary, so that
# macOS grants Bluetooth to the app and not to the shell.
dotnet build clients/maui/Zaffre/Zaffre.csproj -f net11.0-maccatalyst -t:Rebuild
open clients/maui/Zaffre/bin/Debug/net11.0-maccatalyst/maccatalyst-arm64/Zaffre.app

# Swift, Mac Catalyst
lib/zaffre.swift

# Kotlin, attached Android phone
cd clients/kotlin && ./gradlew :app:installDebug

# Flutter, attached phone
cd clients/flutter/zaffre_flutter && flutter run -d <device id>

# React Native, attached iPhone
cd clients/react-native && npm install
cd zaffre_rn && npx expo prebuild --platform ios
npx expo run:ios --device <udid> --no-bundler
npx expo start
```

## Documents

- [Build & deploy](documents/build-deploy.md): the Nordic toolchain and the `lib` scripts.
- [Clients](documents/clients.md): builds and hardware tests for the five clients.
- [Noise link security](documents/security.md): the handshake, pairing, and finding a paired device.
- [GATT framing](documents/ble-framing.md): how messages are segmented.

## License

MIT; see [LICENSE](LICENSE). The exceptions are `firmware/common/src/app_main.c`, `firmware/noise/Kconfig`, and `firmware/noise/prj.conf`, which derive from Nordic's peripheral_uart sample and are under [LicenseRef-Nordic-5-Clause](LICENSES/LicenseRef-Nordic-5-Clause.txt). Those files may only be used with a Nordic Semiconductor ASA chip.
