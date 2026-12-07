// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/// Firmware update for BlueConnect devices. Nordic's MCUmgr library runs the
/// update sequence on Android and iOS, and its frames are carried by a
/// [McuMgrLink] that the app implements over a Noise session.
library;

export 'src/firmware_updater.dart';
