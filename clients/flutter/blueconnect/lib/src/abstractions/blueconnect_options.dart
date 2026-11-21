// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/// Values shared with the firmware.
abstract final class BlueConnectConstants {
  static const scannerExpiration = Duration(seconds: 60);
  static const verdigrisServiceUuid = '2B200001-465F-4625-94D8-37EC5C99BFB3';
  static const verdigrisRxCharacteristicUuid = '2B200002-465F-4625-94D8-37EC5C99BFB3';
  static const verdigrisTxCharacteristicUuid = '2B200003-465F-4625-94D8-37EC5C99BFB3';
  static const manufacturerCompanyId = 0xFFFF;
  static const lowPrivilegePairedFlag = 0x01;
  static const highPrivilegePairedFlag = 0x02;
  static const securedStatusMask = lowPrivilegePairedFlag | highPrivilegePairedFlag;

  /// The format version of the manufacturer data, the byte after the status
  /// byte. Version 1 is followed by two identity tokens, low slot then high.
  static const advertisementFormatVersion = 0x01;
  static const identityTokenNonceLength = 4;
  static const identityTokenTagLength = 4;

  /// One identity token: a nonce followed by a truncated MAC.
  static const identityTokenLength = identityTokenNonceLength + identityTokenTagLength;

  /// Shown for a device that advertises no name. The firmware advertises its
  /// serial number only while it is in pairing mode.
  static const anonymousDeviceName = 'Verdigris';

  /// The name shown for a device: "Verdigris NNNN" when it advertises its
  /// serial number NNNN as its local name, and "Verdigris" when it
  /// advertises none. The firmware sends only the digits, to save
  /// advertising bytes.
  static String displayName(String? advertisedName) {
    if (advertisedName == null || advertisedName.isEmpty) return anonymousDeviceName;
    return advertisedName.startsWith(anonymousDeviceName) ? advertisedName : '$anonymousDeviceName $advertisedName';
  }
}

/// Connection and command policy. The app uses the defaults as they stand;
/// there is no configuration file.
final class BlueConnectOptions {
  const BlueConnectOptions({
    this.connectTimeout = const Duration(seconds: 15),
    this.commandTimeout = const Duration(seconds: 10),
    this.connectRetryTimeout = const Duration(seconds: 30),
    this.retryOnlyWhileAdvertising = true,
    this.minCycleDelay = const Duration(seconds: 1),
    this.maxCycleDelay = const Duration(seconds: 5),
    this.isEchoVerificationEnabled = true,
    this.serviceUuid = BlueConnectConstants.verdigrisServiceUuid,
    this.rxCharacteristicUuid = BlueConnectConstants.verdigrisRxCharacteristicUuid,
    this.txCharacteristicUuid = BlueConnectConstants.verdigrisTxCharacteristicUuid,
    this.manufacturerCompanyId = BlueConnectConstants.manufacturerCompanyId,
  });

  final Duration connectTimeout;
  final Duration commandTimeout;

  /// The whole retry window. Zero retries until the caller stops.
  final Duration connectRetryTimeout;
  final bool retryOnlyWhileAdvertising;
  final Duration minCycleDelay;
  final Duration maxCycleDelay;
  final bool isEchoVerificationEnabled;
  final String serviceUuid;
  final String rxCharacteristicUuid;
  final String txCharacteristicUuid;
  final int manufacturerCompanyId;
}
