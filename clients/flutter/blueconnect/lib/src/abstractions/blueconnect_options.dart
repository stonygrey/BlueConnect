// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'product_constants.dart';

/// Values shared with the firmware.
abstract final class BlueConnectConstants {
  static const scannerExpiration = Duration(seconds: 60);
  static const linkServiceUuid = ProductConstants.serviceUuid;
  static const linkRxCharacteristicUuid = ProductConstants.rxCharacteristicUuid;
  static const linkTxCharacteristicUuid = ProductConstants.txCharacteristicUuid;
  static const manufacturerCompanyId = ProductConstants.manufacturerCompanyId;
  static const lowPrivilegeRegisteredFlag = 0x01;
  static const highPrivilegeRegisteredFlag = 0x02;
  static const securedStatusMask = lowPrivilegeRegisteredFlag | highPrivilegeRegisteredFlag;

  /// The model code is bits 7 to 5 of the status byte: the byte shifted right
  /// by this count. Bits 4 to 2 are reserved.
  static const modelStatusShift = 5;

  /// The format version of the manufacturer data, the byte after the status
  /// byte. Version 1 is followed by two identity tokens, low slot then high.
  static const advertisementFormatVersion = 0x01;
  static const identityTokenNonceLength = 4;
  static const identityTokenTagLength = 4;

  /// One identity token: a nonce followed by a truncated MAC.
  static const identityTokenLength = identityTokenNonceLength + identityTokenTagLength;

  /// Shown for a device that advertises no name. The firmware advertises its
  /// serial number only while it is in registration mode.
  static const anonymousDeviceName = ProductConstants.deviceName;

  /// The name shown for a device: `<name> NNNN` when it advertises its
  /// serial number NNNN as its local name, and `<name>` when it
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
    this.serviceUuid = BlueConnectConstants.linkServiceUuid,
    this.rxCharacteristicUuid = BlueConnectConstants.linkRxCharacteristicUuid,
    this.txCharacteristicUuid = BlueConnectConstants.linkTxCharacteristicUuid,
    this.manufacturerCompanyId = BlueConnectConstants.manufacturerCompanyId,
    this.logPlaintext = true,
  });

  final Duration connectTimeout;
  final Duration commandTimeout;

  /// The whole retry window. Zero retries until the caller stops.
  final Duration connectRetryTimeout;
  final bool retryOnlyWhileAdvertising;
  final Duration minCycleDelay;
  final Duration maxCycleDelay;

  final String serviceUuid;
  final String rxCharacteristicUuid;
  final String txCharacteristicUuid;
  final int manufacturerCompanyId;

  /// When true, a link logs each request and response as plaintext, in a
  /// `_BLE_IO plain` line beside the `message` line that holds the same bytes
  /// encrypted. It is true by default but may be disabled if necessary. A log
  /// then holds everything the commands carried, so a product whose commands
  /// carry secrets sets it to false. `SecurePeripheral` reads the value when it
  /// is constructed, so a session keeps the setting it was created with.
  final bool logPlaintext;

  /// These options with [logPlaintext] replaced.
  BlueConnectOptions withLogPlaintext(bool logPlaintext) => BlueConnectOptions(
        connectTimeout: connectTimeout,
        commandTimeout: commandTimeout,
        connectRetryTimeout: connectRetryTimeout,
        retryOnlyWhileAdvertising: retryOnlyWhileAdvertising,
        minCycleDelay: minCycleDelay,
        maxCycleDelay: maxCycleDelay,
        serviceUuid: serviceUuid,
        rxCharacteristicUuid: rxCharacteristicUuid,
        txCharacteristicUuid: txCharacteristicUuid,
        manufacturerCompanyId: manufacturerCompanyId,
        logPlaintext: logPlaintext,
      );
}
