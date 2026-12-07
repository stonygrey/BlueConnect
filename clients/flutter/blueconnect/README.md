<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# blueconnect

| Folder | Contents |
|---|---|
| `lib/src/abstractions` | `BleScanner`, `BlePeripheral`, `Advertisement`, `BlueConnectOptions`, and the exceptions. |
| `lib/src/core` | `SegmentLink` (`documents/ble-framing.md`), the `AdvertisementRegistry` that every backend shares, and `IoLog`, which prints the lines `zaffre trace` parses. |
| `lib/src/secure` | `SecureLink`, the initiator of the Noise XX and IK link over [Torann](https://pub.dev/packages/torann) (`documents/security.md`), the parsers of the `SGNK1` and `SGNE1` QR payloads, and the client endorsement. |
| `lib/src/link` | `SecurePeripheral`: the link commands, and `send` for an application's own commands. |
| `lib/src/ble` | The scanner and peripheral of the `blueconnect_native` plugin. |
| `lib/src/generated` | Protobuf code that `lib/generate` writes from `proto/link.proto`. It is checked in. |

`SecureLink` is the initiator only. The responder is the firmware, and
the tests use Torann's responder. `test/pipes.dart` is the test double
for a peripheral.
