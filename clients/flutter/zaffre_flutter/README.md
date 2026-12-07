<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# zaffre_flutter

| Path | Contents |
|---|---|
| `lib/main.dart` | Builds the object graph and hands it to the widget tree through `provider`. |
| `lib/data` | The credential store (`flutter_secure_storage`), the registration repository, and the selected device. |
| `lib/domain` | The command runner, the application commands of `proto/application.proto`, the MCUmgr commands, the soak loop, and the toast texts. |
| `lib/ui` | The `ChangeNotifier` view models and the screens. |

```bash
flutter test integration_test/loopback_test.dart -d <device id>        # Torann on the device, no board
flutter test integration_test/hardware_flow_test.dart -d <device id>   # against the DK
flutter run -d <device id>
```

The hardware test needs the board advertising, the Bluetooth permissions
granted, and `lib/device confirm` running in a loop. The iOS team is set
in `ios/Flutter/Signing.local.xcconfig`, copied from the `.example` next
to it. The full method and the release build for the iPhone are in
`documents/clients.md`.

The macOS target is not supported, because `flutter_secure_storage`
needs the `keychain-access-groups` entitlement there, which a local
build does not have.
