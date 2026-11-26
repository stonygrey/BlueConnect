<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# Clients

Five apps drive the Verdigris device over BLE: `clients/maui`,
`clients/swift`, `clients/kotlin`, `clients/flutter`, and
`clients/react-native`. Each one runs its platform's build of
[Torann](https://github.com/stonygrey/torann) against the firmware,
which implements the same link protocol independently in C.

Each client covers Noise XX and IK with mutual key pinning, the button
ceremony, USB provisioning, enrollment and optional client endorsement.

## Layout

Each client keeps its protocol code in a module with no platform
dependency, so its tests run without a device. The radio backend and the
screens are in the app.

| Client | Protocol module | App | Backend |
|---|---|---|---|
| `clients/maui` | `StonyGrey/BlueConnect/{Abstractions,Core,Secure,Verdigris}` | `Zaffre/` (.NET MAUI, Blazor Hybrid) | `StonyGrey/BlueConnect/{CoreBluetooth,Droid,WinRT}` |
| `clients/swift` | `BlueConnect/Sources/BlueConnect` (SwiftPM) | `ZaffreSwift/` (SwiftUI, xcodegen) | `BlueConnect/Sources/BlueConnectCoreBluetooth` |
| `clients/kotlin` | `blueconnect/` (Gradle JVM module) | `app/` (Jetpack Compose) | `app/.../zaffre/ble` (`BluetoothGatt`) |
| `clients/flutter` | `blueconnect/` (Flutter package) | `zaffre_flutter/` | `blueconnect/lib/src/ble` (`universal_ble`) |
| `clients/react-native` | `blueconnect/` (npm workspace package) | `zaffre_rn/` (Expo Router) | `blueconnect/src/ble` (`react-native-ble-plx`) |

Each app is written the way its platform's own guidance suggests. In
all five, `SecureLink` is the initiator only. The responder is the
firmware, and the tests use Torann's responder.

## Choosing the device

Every app has five tabs: Devices, Noise, High, Low, and Tools. The
Devices tab lists what is advertising. The other tabs work with the
device selected there, paired or not.

An app can pair with any number of devices, in either tier or both. A
device holds one client per tier. The pairings are stored as one JSON
document under `zaffre.pairings`, one record per device. The app's own
identity for a tier is shared by all devices. A provisioned credential
brings its own private key, which is used with that device only.

The device changes its address when its pairing state changes, when
pairing mode starts or ends, and every 15 minutes while it is anonymous.
The scanner recognizes a paired device by its identity tokens and keeps
it under one id
([security.md](security.md#a-stable-id-in-the-scanner)). A
device the app is not paired with gets a new id with each address.

A command finds the selected device by that id. When the app is not
paired with the device and it was selected by a name with a serial
number, the command also looks for that name, so the selection survives
the address change at the start or end of pairing mode.

The token key needs X25519, HKDF-SHA256, and HMAC-SHA256. Torann does
not expose a raw key agreement, so each client takes them elsewhere:

| Client | Cryptography |
|---|---|
| MAUI | BouncyCastle `X25519`, .NET `HKDF` and `HMACSHA256` |
| Swift | CryptoKit |
| Kotlin | JCA `XDH` and `HmacSHA256` |
| Flutter | `cryptography` 2.9.0 and `crypto` 3.0.7 |
| React Native | `@noble/curves` 1.9.7 and `@noble/hashes` 1.8.0 |

Every client tests the same fixed vector, built from the RFC 7748
section 6.1 key pairs.

## Firmware update

The Tools tab of each app has a firmware update card. It reads the
version the device runs, takes a `zephyr.signed.bin` file from the
platform's file picker, and sends it. The app must be paired with the
device in the high tier. The design
is in [security.md](security.md#firmware-update), and the image comes
from the firmware build described in
[build-deploy.md](build-deploy.md#firmware-signing-and-update).

| Client | MCUmgr client | Where |
|---|---|---|
| MAUI | `StonyGrey.McuMgr` 0.1.0 | NuGet dependency of the app |
| Swift | Nordic `iOSMcuManagerLibrary` 1.15.1 | SwiftPM dependency of the app |
| Kotlin | Nordic `mcumgr-core` 3.4.1 | Gradle dependency of the app |
| Flutter | Nordic's two libraries | `clients/flutter/blueconnect_dfu` (plugin) |
| React Native | Nordic's two libraries | `clients/react-native/blueconnect-dfu` (Expo module) |

Nordic's libraries run natively. In the Flutter and React Native
clients the Noise session is in Dart or TypeScript, so the plugin passes
each MCUmgr frame to that side and waits for the reply frame.

A message longer than one ATT value is sent as several. Only the last
value of a message is acknowledged, so the others are sent several to a
connection event. This applies to every message, and a short command is
one value, which is acknowledged.

A short connection interval is requested only for an update. On Android
the app requests it when the update opens its session, through
`ThroughputControl`, an optional interface apart from the peripheral
interface. On the other platforms the app has no such call, and the
device requests the interval when an image upload starts.

## QR provisioning

Each pairing card has a Scan QR button for the two payloads that
`lib/device` prints:

- `SGNK1:<L|H>:<base64url 64 bytes>[:<NAME>]`, from `noise-provision
  low|high`. The app adopts the identity in the QR and pins the device
  key. It sends nothing.
- `SGNE1:<base64url 64 bytes>[:<NAME>]`, from `noise-provision enroll`.
  The app opens one session as the enrollment key, sends `Enroll` with
  its own low-tier public key, and pins the device key. The enrollment
  key is not stored.

A payload scanned on the wrong card is refused. The MAUI app on Windows
has no scanner.

## Storage and endorsement

Identities, pairings, and endorsements are kept in the platform's secure
store: the Keychain on iOS, `EncryptedSharedPreferences` on Android,
`flutter_secure_storage` on Flutter, and `expo-secure-store` on React
Native. Mac Catalyst uses `UserDefaults`, because a Keychain access
group needs a provisioning profile that a local build does not have.

Each app logs `ZAFFRE-NOISE-PUB: <Low|High> <hex> cert=<none|97B>.` at
start. `lib/device noise-ca-sign <hex>` signs that key, and the app
reads the result at start from `noise-{low|high}.cert`:

| Client | Directory |
|---|---|
| MAUI | `FileSystem.AppDataDirectory` |
| Swift | Application Support |
| Kotlin | `Context.filesDir` |
| Flutter | `getApplicationSupportDirectory` |
| React Native | `Paths.document` |

An app stores an endorsement only for its own key, because the device
aborts a handshake that carries one for another key. The app sends it in
Noise XX message 3. No client verifies the signature. The CA root is in
the device only.

## Supported OS versions

The Swift, Kotlin, Flutter, and React Native clients target iOS 26,
macOS 26, and Android API 34 and later. The MAUI client targets iOS and
Mac Catalyst 17.0, Android API 26, and Windows 10.0.22621.0.

## Protobuf code

The MAUI client generates its C# code at build. `lib/gen-proto`
generates the Swift, Kotlin, Dart, and TypeScript code from
`proto/verdigris.proto`, and the result is checked in.
`lib/gen-proto --check` fails when the checked-in code is stale. The
script needs `protoc` and `protoc-gen-swift` from Homebrew,
`protoc-gen-dart` from `dart pub global activate protoc_plugin`, and
`npm install` in `clients/react-native`.

## Torann

Every client takes Torann from its platform's registry. A Torann release
is a version change in each of these files:

- `clients/maui/StonyGrey/BlueConnect/Secure/BlueConnect.Secure.csproj`
- `tools/Provision/Provision.csproj`
- `clients/swift/BlueConnect/Package.swift`
- `clients/kotlin/gradle/libs.versions.toml`
- `clients/flutter/blueconnect/pubspec.yaml`
- `clients/flutter/zaffre_flutter/pubspec.yaml`
- `clients/react-native/zaffre_rn/package.json`

## Build and run

Apple builds read the signing team from a local file that is not in the
repository. Each client has an example file to copy.

Android builds need Android Studio for the SDK and its bundled JDK. The
Bluetooth permissions can be granted from the shell:

```bash
adb shell pm grant <application id> android.permission.BLUETOOTH_SCAN
adb shell pm grant <application id> android.permission.BLUETOOTH_CONNECT
```

On the Mac, start an app with `open`. Starting the bundle binary from a
shell makes the shell the process that needs the Bluetooth grant, and
the app crashes.

### MAUI

The build needs the .NET SDK (11.0.100) and the MAUI workload. On an
Apple silicon Mac it also needs Rosetta 2, because the `protoc` in
Grpc.Tools is Intel only.

```bash
dotnet workload install maui ios
softwareupdate --install-rosetta --agree-to-license
cp clients/maui/Zaffre/Directory.Build.local.props.example \
   clients/maui/Zaffre/Directory.Build.local.props     # set DevelopmentTeam

dotnet test tests/BlueConnect.Core.Tests               # no device

# Mac Catalyst
dotnet build clients/maui/Zaffre/Zaffre.csproj -f net11.0-maccatalyst
open clients/maui/Zaffre/bin/Debug/net11.0-maccatalyst/maccatalyst-arm64/Zaffre.app

# iPhone
dotnet build clients/maui/Zaffre/Zaffre.csproj -f net11.0-ios -p:RuntimeIdentifier=ios-arm64
xcrun devicectl device install app --device <udid> \
  clients/maui/Zaffre/bin/Debug/net11.0-ios/ios-arm64/Zaffre.app

# Android
dotnet build clients/maui/Zaffre/Zaffre.csproj -f net11.0-android -t:Install \
  "-p:JavaSdkDirectory=/Applications/Android Studio.app/Contents/jbr/Contents/Home" \
  "-p:AndroidSdkDirectory=$HOME/Library/Android/sdk"

# Windows
dotnet build clients/maui/Zaffre/Zaffre.csproj -f net11.0-windows10.0.26100.0
```

An iPhone build needs a provisioning profile for the bundle id in
`ApplicationId`. A fork sets `ApplicationId` in the local props file to
a name its own team controls. If Xcode is newer than the .NET iOS
workload expects, add `-p:ValidateXcodeVersion=false`.

The iOS simulator has no Bluetooth, so the app registers a simulated
scanner and peripheral there.

Settings are in `clients/maui/Zaffre/appsettings.json`. The app writes
rolling log files and prints their folder as `ZAFFRE-LOG-DIR:`.
`lib/smalt <logfile>` renders a log as HTML.

### Swift

```bash
(cd clients/swift/BlueConnect && swift test)           # no device
cd clients/swift/ZaffreSwift
cp Signing.local.xcconfig.example Signing.local.xcconfig   # set DEVELOPMENT_TEAM

../../../lib/zaffre.swift                              # Mac Catalyst: generate, build, open

# iPhone
xcodegen generate
xcodebuild -project ZaffreSwift.xcodeproj -scheme ZaffreSwift \
  -destination 'id=<udid>' -derivedDataPath build \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
xcrun devicectl device install app --device <udid> \
  build/Build/Products/Debug-iphoneos/ZaffreSwift.app
```

The two `-allowProvisioning` flags need an Apple ID signed in under
Xcode's Accounts settings.

### Kotlin

```bash
cd clients/kotlin
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
./gradlew :blueconnect:test                            # no device
./gradlew :app:installDebug
```

### Flutter

```bash
cd clients/flutter/blueconnect && flutter test         # no device
cd ../zaffre_flutter
cp ios/Flutter/Signing.local.xcconfig.example ios/Flutter/Signing.local.xcconfig
flutter test integration_test/loopback_test.dart -d <device id>   # Torann on the phone, no board
flutter run -d <device id>
```

`flutter test` leaves a test build on the phone, which shows a blank
screen from the launcher. `flutter run` replaces it. A debug build on an
iPhone runs only under the Flutter tooling, so install a release build
to start the app from the home screen:

```bash
flutter build ios --release
xcrun devicectl device install app --device <udid> build/ios/iphoneos/Runner.app
```

### React Native

The build needs Node 26, npm 11, and CocoaPods.

```bash
cd clients/react-native && npm install
cd blueconnect && npx jest                             # no device
cd ../zaffre_rn
cp signing.local.json.example signing.local.json      # set appleTeamId
npx expo prebuild --platform ios                       # writes ios/
npx expo run:ios --device <udid> --no-bundler
npx expo prebuild --platform android                   # writes android/
npx expo run:android --no-bundler
npx expo start                                         # Metro, for debug builds
```

A debug build loads its JavaScript from Metro, so `expo start` must be
running. A release build (`--configuration Release`) carries its own
bundle. Run `expo prebuild` again after a change to `app.json`.

`zaffre_rn/plugins/withSceneLifecycle.js` makes the generated iOS app
adopt the UIScene lifecycle, which iOS 27 requires at launch.

## Hardware test

The Swift, Kotlin, Flutter, and React Native apps each have a UI test
that runs the whole flow against a board. The test pairs High then Low,
reads and writes the serial number on High, runs Echo on both tiers,
checks that Low is refused the serial number, runs three loop cycles,
and unpairs. The serial number write changes the board's address, so
the later steps pass only if the scanner kept the board under one id.

Pairing needs the button within 30 s. `lib/device confirm` stands in
for the press over USB. Run it in a loop for the length of the test:

```bash
while true; do lib/device confirm 2>&1 | grep -E 'confirmed|Paired'; sleep 1; done
```

Then run the test:

```bash
# Swift, from clients/swift/ZaffreSwift. The Mac must be unlocked.
xcodebuild -project ZaffreSwift.xcodeproj -scheme ZaffreSwift \
  -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath build \
  -only-testing:ZaffreSwiftUITests/HardwareFlowTests test

# Kotlin
./gradlew :app:connectedDebugAndroidTest

# Flutter
flutter test integration_test/hardware_flow_test.dart -d <device id>

# React Native: the app must be installed
clients/react-native/zaffre_rn/uitests/run <udid>
```

The phone must stay awake and unlocked for an Android run. `flutter
test` reinstalls the app on each run, which resets its Bluetooth
permissions, so grant them again as the run starts.

If other boards are in range, the test picks the board that advertises
a serial number. Only one board should be unpaired during a run.

The QR flows have no automated test against the board. The payload
parsers are unit tested, and the flows were checked by hand.

A device holds one client per tier, so each app's pairing replaces the
previous app's. `lib/device clear all` empties both slots.
