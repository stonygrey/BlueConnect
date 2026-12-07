// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect

/// The `BlueConnectOptions` that each `SecurePeripheral` is created with.
/// `BlueConnectOptions` is a struct, so `DeviceSession`, `CommandRunner`,
/// `SoakLoop`, and `McuMgrSessions` share this object and read `current`
/// each time they create a session. `LinkLog` sets `current.logPlaintext`,
/// which the next session is then created with.
@MainActor
final class SessionOptions {
    var current = BlueConnectOptions()
}
