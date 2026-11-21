// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'blueconnect_options.dart';

/// The current RSSI sample and the extremes seen so far, in dBm.
final class Rssi {
  const Rssi(this.valueDbm, this.minDbm, this.maxDbm);

  const Rssi.single(int dbm) : this(dbm, dbm, dbm);

  final int valueDbm;
  final int minDbm;
  final int maxDbm;
}

/// The manufacturer data of one advertisement, after the company id: a status
/// byte, a format version, and the identity tokens.
final class AdvertisedState {
  const AdvertisedState(this.isSecured, this.identityTokens);

  /// Bit 0 or 1 of the status byte: at least one tier is pinned.
  final bool isSecured;

  /// The two identity tokens, low slot then high. Empty unless the format
  /// version is [BlueConnectConstants.advertisementFormatVersion].
  final Uint8List identityTokens;

  /// Parses the bytes that follow the company id. Returns null when there is
  /// no status byte.
  static AdvertisedState? parse(List<int> payload) {
    if (payload.isEmpty) return null;
    const tokensLength = 2 * BlueConnectConstants.identityTokenLength;
    final hasTokens =
        payload.length >= 2 + tokensLength && payload[1] == BlueConnectConstants.advertisementFormatVersion;
    return AdvertisedState(
      payload[0] & BlueConnectConstants.securedStatusMask != 0,
      hasTokens ? Uint8List.fromList(payload.sublist(2, 2 + tokensLength)) : Uint8List(0),
    );
  }
}

/// One scanned device as last seen. A value snapshot: the scanner publishes a
/// new one on every packet.
final class Advertisement {
  const Advertisement({
    required this.id,
    required this.platformId,
    required this.localName,
    required this.isConnectable,
    required this.isSecured,
    required this.identityTokens,
    required this.rssi,
    required this.timestamp,
  });

  /// Identifies the device. For a device that the scanner recognizes by one
  /// of its `BleScanner.identityKeys`, the id stays the same when the device
  /// changes address. For any other device it is [platformId], which changes
  /// with the address.
  final String id;

  /// The id the platform reported for the last advertisement: the MAC
  /// address on Android and a UUID on Apple. The firmware advertises from a
  /// private address that changes, and this id changes with it.
  final String platformId;
  final String localName;
  final bool isConnectable;

  /// Bit 0 or 1 of the status byte: at least one tier is pinned.
  final bool isSecured;

  /// The advertised identity tokens, low slot then high; empty when the
  /// advertisement carries none.
  final Uint8List identityTokens;
  final Rssi rssi;
  final DateTime timestamp;
}
