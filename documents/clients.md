<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# Clients

Six clients connect to the device over BLE: the apps in
`clients/maui`, `clients/swift`, `clients/kotlin`, `clients/flutter`,
and `clients/react-native`, and the command-line tool in
`tools/Zaffre.Cli`. Each one uses its platform's build of
[Torann](https://github.com/stonygrey/torann). The firmware implements
the same link protocol independently in C.

A client's library carries the link commands of `proto/link.proto`. The
commands of `proto/application.proto` are in the app. A command connects
for itself and disconnects afterwards, unless the user has opened a
session with Connect on the device's page. Commands, MCUmgr, and a
firmware update then use that session.

## Layout

Each client keeps its protocol code in a module with no platform
dependency, so its tests run without a device.

| Client | Protocol module | App | Backend |
|---|---|---|---|
| `clients/maui` | `StonyGrey/BlueConnect/{Abstractions,Core,Secure,Link}` | `Zaffre/` (.NET MAUI, Blazor Hybrid) | `StonyGrey/BlueConnect/{CoreBluetooth,Droid,WinRT}` |
| `clients/swift` | `BlueConnect/Sources/BlueConnect` (SwiftPM) | `ZaffreSwift/` (SwiftUI, xcodegen) | `BlueConnect/Sources/BlueConnectCoreBluetooth` |
| `clients/kotlin` | `blueconnect/` (Gradle JVM module) | `app/` (Jetpack Compose) | `blueconnect-android/` (`BluetoothGatt`) |
| `clients/flutter` | `blueconnect/` (Flutter package) | `zaffre_flutter/` | `blueconnect_native/` (plugin) |
| `clients/react-native` | `blueconnect/` (npm workspace package) | `zaffre_rn/` (Expo Router) | `blueconnect/src/ble` (`react-native-ble-plx`) |

The command-line tool uses the protocol module and the backends of
`clients/maui`. In every client, `SecureLink` is the initiator only.
The responder is the firmware, and the tests use Torann's responder.

## Command-line tool

`tools/Zaffre.Cli` runs on macOS and Windows. `lib/zaffre` builds and
runs it on a Mac, and `lib\zaffre.ps1` on Windows. `--help` lists the
commands. `lib/publish-zaffre` builds a program for either system that
runs with no .NET installed. The tool is built on
`clients/maui/Zaffre.Core`, which holds the MAUI app's services and has
no user interface. It has one command for each command in
`proto/application.proto`. `zaffre shell` runs one command for each line
of a file or of standard input, and `zaffre run` runs a JavaScript file
([scripting.md](scripting.md)).

The macOS build needs the .NET `macos` workload (`dotnet workload
install macos`). The Windows build needs no workload.

The exit code is 0, 1 when the device or the link failed a command, 2
when a command line is not valid, and 130 after Control-C. The tool
keeps its keys and registrations in `store.json`, under
`~/Library/Application Support/zaffre-cli` on macOS and
`%APPDATA%\zaffre-cli` on Windows. The file is a credential.

`--trace`, on any command, prints the link traffic on standard error,
and `--help` describes its values. `--log <file>` writes the traffic to
a file, which `zaffre trace` prints. The file holds the requests and
responses in plaintext, because the frames cannot be decrypted
afterwards.

```bash
lib/zaffre get-temperature --trace commands
lib/zaffre shell --file commands.txt --trace all --log run.log
lib/zaffre trace run.log --trace frames,hex
lib/zaffre get-temperature --trace all,notes --trace-file run.html
```

## Link log

Each app keeps the most recent link traffic of its sessions in memory,
with the requests and responses in plaintext. The app exports the log as
a file, which `zaffre trace` prints:

```bash
lib/zaffre trace zaffre-link-20261201-062419.log --trace all,notes
```

A request adds a `plain` line, a `message` line, and a `segment` line
for each segment written. Its response adds the same lines as it is
read.

## Registrations

An app can register with any number of devices, in either tier or both. A
device holds one client per tier. The scanner recognizes a registered device
by its identity tokens and keeps it under one id as its address changes
([security.md](security.md#a-stable-id-in-the-scanner)).

## Firmware update and MCUmgr

An app sends a `zephyr.signed.bin` file to a device it is registered with in
the high tier. The design is in
[security.md](security.md#firmware-update), and the image comes from the
firmware build described in
[build-deploy.md](build-deploy.md#firmware-signing-and-update). The apps use the Nordic MCUmgr where available.

## QR provisioning

Each app scans the two payloads that `lib/device` prints:

- `SGNK1:<L|H>:<base64url 64 bytes>[:<NAME>]`, from `noise-provision
  low|high`. The app adopts the identity in the QR and pins the device
  key. It sends nothing.
- `SGNE1:<base64url 64 bytes>[:<NAME>]`, from `noise-provision enroll`.
  The app opens one session as the enrollment key, sends `Enroll` with
  its own low-tier public key, and pins the device key. The enrollment
  key is not stored.

The MAUI app on Windows has no scanner.

## Storage and endorsement

On iOS and Android, identities, registrations, and endorsements are kept in the platform's secure
store.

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

## Supported OS versions

The Swift, Kotlin, Flutter, and React Native clients target iOS 26,
macOS 26, and Android API 34 and later. The MAUI client targets iOS and
Mac Catalyst 17.0, Android API 26, and Windows 10.0.22621.0.

## Protobuf code

The MAUI client generates its C# code at build. `lib/generate`
generates the Swift, Kotlin, Dart, and TypeScript code, and the result
is checked in.

`lib/generate --check` fails when the checked-in code is stale. The
script needs `python3`, `protoc` and `protoc-gen-swift` from Homebrew,
`protoc-gen-dart` from `dart pub global activate protoc_plugin`, and
`npm install` in `clients/react-native`.

## Build and run

Apple builds read the signing team from a local file that is not in the
repository. Each client has an example file to copy.

On the Mac, start an app with `open`. Starting the bundle binary from a
shell makes the shell the process that needs the Bluetooth grant, and
the app crashes.

Android builds need Android Studio for the SDK and its bundled JDK. The
Bluetooth permissions can be granted from the shell:

```bash
adb shell pm grant <application id> android.permission.BLUETOOTH_SCAN
adb shell pm grant <application id> android.permission.BLUETOOTH_CONNECT
```

### MAUI

The build needs the .NET SDK, the MAUI workload, and Rosetta 2 on an
Apple silicon Mac.

```bash
dotnet workload install maui ios
softwareupdate --install-rosetta --agree-to-license
cp clients/maui/Zaffre/Directory.Build.local.props.example \
   clients/maui/Zaffre/Directory.Build.local.props     # set DevelopmentTeam

dotnet test tests/BlueConnect.Core.Tests               # no device
dotnet test tests/Zaffre.Core.Tests                    # no device

# Mac Catalyst
dotnet build clients/maui/Zaffre/Zaffre.csproj -f net11.0-maccatalyst
open "clients/maui/Zaffre/bin/Debug/net11.0-maccatalyst/maccatalyst-arm64/Zaffre .NET.app"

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
scanner and peripheral there. The app writes rolling log files and
prints their folder as `ZAFFRE-LOG-DIR:`.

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

The `blueconnect_native` plugin runs the Kotlin and Swift backends. Its
Android build includes `clients/kotlin` as a composite build, so the two
Android builds pin the same AGP and Gradle. Its iOS and macOS build
needs Swift Package Manager
(`flutter config --enable-swift-package-manager`).

`flutter test` leaves a test build on the phone, which shows a blank
screen from the launcher. `flutter run` replaces it. A debug build on an
iPhone runs only under the Flutter tooling, so install a release build
to start the app from the home screen:

```bash
flutter build ios --release
xcrun devicectl device install app --device <udid> build/ios/iphoneos/Runner.app
```

### React Native

The build needs Node, npm, and CocoaPods.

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

## Hardware test

The Swift, Kotlin, Flutter, and React Native apps each have a UI test
that registers both tiers, runs commands on each, runs the soak test, and
unregisters. Registration needs the button, and `lib/device confirm` confirms it
over USB in place of the press. Run it in a loop for the length of the
test:

```bash
while true; do lib/device confirm 2>&1 | grep -E 'confirmed|Registered'; sleep 1; done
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
permissions, so grant them again as the run starts. Only one board
should be unregistered during a run.

A device holds one client per tier, so each app's registration replaces the
previous app's. `lib/device clear all` empties both slots.
