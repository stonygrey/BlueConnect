// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/// The Dart client library for BlueConnect devices: segments, frames, the Noise
/// link over Torann, the link commands, and the backend of the
/// blueconnect_native plugin. The protocol code depends on no platform API;
/// the backend is the only part that communicates with a radio.
library;

export 'src/abstractions/advertisement.dart';
export 'src/abstractions/ble_peripheral.dart';
export 'src/abstractions/ble_scanner.dart';
export 'src/abstractions/blueconnect_options.dart';
export 'src/abstractions/exceptions.dart';
export 'src/abstractions/product_constants.dart';
export 'src/ble/backend_peripheral.dart';
export 'src/ble/backend_scanner.dart';
export 'src/core/ad_structures.dart';
export 'src/core/async_gate.dart';
export 'src/core/io_log.dart';
export 'src/core/receive_queue.dart';
export 'src/core/segment_header.dart';
export 'src/core/segment_link.dart';
export 'src/generated/link.pb.dart';
export 'src/generated/link.pbenum.dart';
export 'src/link/secure_peripheral.dart';
export 'src/secure/advertising_identity.dart';
export 'src/secure/client_endorsement.dart';
export 'src/secure/frame_type.dart';
export 'src/secure/link_protocol.dart';
export 'src/secure/noise_payloads.dart';
export 'src/secure/secure_link.dart';
