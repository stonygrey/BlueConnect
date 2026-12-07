<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# BlueConnect / Zaffre

This repository demonstrates one approach to building a BLE product where security and privacy are critical and implemented at the application level. The repository contains firmware for a Nordic development kit and Zaffre, an engineering app for the device. The code is not production ready, and it has not been independently audited.

**Security**

- Every connection is encrypted and mutually authenticated with Noise, through [Torann](https://github.com/stonygrey/torann), Bluetooth bonds being optional.
- A client registers with a button press on the device, or by scanning a QR code that `lib/device` prints.
- The device supports one low-privilege client and one high-privilege client, and it runs a command only in a tier that allows it.
- A registered client recognizes an [RPA](https://www.bluetooth.com/blog/enhancing-device-privacy-and-energy-efficiency-with-bluetooth-randomized-rpa-updates/)-enabled device from similarly rotating tokens in the advertisement.
- The device can be set to accept only clients whose key the product's own CA has signed.
- Firmware updates are signed, sent over an encrypted link and can only be initiated on the high privilege tier.

**Zaffre**

- Zaffre has six clients: a command-line tool for macOS and Windows, and apps in .NET MAUI, Swift, Kotlin, Flutter, and React Native.
- The command-line tool runs single commands, files of commands, and JavaScript scripts, and it can print or log the [link traffic](tools/Zaffre.Cli/samples/echo-link.html).
- The apps break down each advertisement, graph signal strength, and run a connection soak test.

BLE link-layer encryption is not enabled by default but there's nothing here that prevents its use. A phone does not have to bond with each peripheral to keep track of it across address changes, including peripherals whose advertisements contain no identifying information (e.g. a serial number).

## Zaffre

Zaffre is an engineering app for the device. It supports link authentication and connectivity as described elsewhere.

|  |  |  |
|:----:|:-----:|:----:|
| ![Find](documents/scan.png) | ![Secure](documents/noise.png) | ![Run](documents/high.png) |

There are six clients:

| Client | Stack | Platforms |
|---|---|---|
| `tools/Zaffre.Cli` | C#, .NET, command line | macOS, Windows |
| `clients/maui` | C#, .NET MAUI | iOS, Android, Mac Catalyst, Windows |
| `clients/swift` | Swift, SwiftUI | iOS, Mac Catalyst |
| `clients/kotlin` | Kotlin, Jetpack Compose | Android |
| `clients/flutter` | Dart, Flutter | iOS, Android |
| `clients/react-native` | TypeScript, React Native with Expo | iOS, Android |

Each client keeps its protocol code in a platform-independent library, so its tests run without a board.

## Firmware

The firmware (`firmware/noise/`) runs on the [nRF54L15-DK](https://www.digikey.com/en/products/detail/nordic-semiconductor-asa/NRF54L15-DK/25601516) by default. The GATT service, segmentation, and command dispatch are under `firmware/common/`.

- The first button confirms a low-privilege registration and the second button a high one.
- A short press of either button also starts registration mode, in which the device advertises its serial number. The button can be pressed before the app asks or after.
- A tier can instead be provisioned over USB or enrolled from a QR code, with `lib/device noise-provision`.

The commands are defined in two files. `proto/link.proto` has the commands the libraries send themselves: registration, enrollment, MCUmgr, and `Close`. `proto/application.proto` has the commands of the product, which a product replaces with its own.

## Adapting it to another device

Some steps to adapt this code to your project. An AI agent can do them using the `/adapt` skill.

1. Set the product's values in `lib/product.json`: the GAP device name, the company id, the GATT UUIDs, and a name for each model code that a file under `firmware/noise/boards/` sends as `CONFIG_BLUECONNECT_MODEL`. The three UUIDs share the base in `gatt.base`, and the update image's file name starts with the device name in lower case. `lib/generate` writes the values into the firmware and each library's `ProductConstants` file, so those files are not edited by hand. `lib/product.py` lists them.
2. Replace `proto/application.proto` with the product's commands. Keep the `reserved 1 to 3, 100 to 199;` line in `Request` and `Response`, because `proto/link.proto` uses those field numbers. Set the nanopb buffer sizes in `proto/application.options`.
3. Replace `firmware/common/src/application.c`. `application_handle()` runs a command, and `required_privilege()` gives the tier each command needs. A value that a command keeps across a reset is saved and read back in the same file (e.g. `application_setting()` reads the stored advertising interval at start).
4. Run `lib/generate` which will generate updates for each app based on the changes made steps 1 and 2 above. You probably want to commit these updates.
5. In each app, rewrite the application commands and the Commands page. The commands are in `ApplicationCommands.cs`, `ApplicationCommands.swift`, `ApplicationCommands.kt`, `application_commands.dart`, and `applicationCommands.ts`. Each one encodes a request, calls the library's `send`, and decodes the response.

`lib/zaffre` builds its application commands and its script functions from the descriptors of `proto/application.proto`, so new commands appear automatically.

Each app has its own application id and display name. They are in `clients/maui/Zaffre/Zaffre.csproj`, `clients/swift/ZaffreSwift/project.yml`, `clients/kotlin/app/build.gradle.kts` and its `AndroidManifest.xml`, `clients/react-native/zaffre_rn/app.json`, and, for Flutter, `android/app/build.gradle.kts`, the iOS and macOS Xcode projects, and `ios/Runner/Info.plist` under `clients/flutter/zaffre_flutter`.

Each library logs every request and response in plaintext unless `logPlaintext` in its `BlueConnectOptions` is false.

The two keys are not committed, so a product's checkout makes its own. Every build needs the firmware signing key, so the firmware scripts create `lib/firmware-signing.key` when it does not exist.

## Run it

With nRF Connect SDK v3.4.0 and J-Link installed, build and flash the firmware:

```bash
# default board nrf54l15dk/nrf54l15/cpuapp; BOARD=nrf52840dk/nrf52840 for the older kit,
# BOARD=nrf7002dk/nrf5340/cpuapp for the nRF7002 DK
lib/flash-firmware
```

Each client needs its own toolchain and signing file ([documents/clients.md](documents/clients.md)). Then build and start one:

```bash
# Command line, macOS
lib/zaffre scan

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
- [Clients](documents/clients.md): builds and hardware tests for the six clients.
- [Scripting](documents/scripting.md): the JavaScript functions of `lib/zaffre run`.
- [Noise link security](documents/security.md): the handshake, registration, and finding a registered device.
- [GATT framing](documents/ble-framing.md): how messages are segmented.

## License

MIT; see [LICENSE](LICENSE). The exceptions are `firmware/common/src/app_main.c`, `firmware/noise/Kconfig`, and `firmware/noise/prj.conf`, which derive from Nordic's peripheral_uart sample and are under [LicenseRef-Nordic-5-Clause](LICENSES/LicenseRef-Nordic-5-Clause.txt). Those files may only be used with a Nordic Semiconductor ASA chip.
