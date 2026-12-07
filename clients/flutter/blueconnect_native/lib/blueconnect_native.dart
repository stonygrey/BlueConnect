// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/// The Pigeon interface to the native BLE backends: AndroidScanner and
/// AndroidPeripheral on Android, and CoreBluetoothScanner and
/// CoreBluetoothPeripheral on iOS and macOS. The blueconnect package wraps it
/// in its `BleScanner` and `BlePeripheral` interfaces; an app does not call it.
library;

export 'src/messages.g.dart';
