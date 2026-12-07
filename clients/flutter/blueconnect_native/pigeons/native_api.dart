// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT
//
// The Pigeon definition of the plugin's two interfaces. Regenerate the Dart,
// Swift, and Kotlin files with `dart run pigeon --input pigeons/native_api.dart`
// from clients/flutter/blueconnect_native.
//
// The host runs the scanner and the peripherals of the native libraries:
// AndroidScanner and AndroidPeripheral from clients/kotlin/blueconnect-android,
// and CoreBluetoothScanner and CoreBluetoothPeripheral from
// clients/swift/BlueConnect. Their AdvertisementRegistry recognizes registered
// devices, keeps the scan cache, and builds each advertisement. Dart receives
// every scan event with the whole advertisement, and keeps a copy of the cache
// for its synchronous calls.

import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/messages.g.dart',
    swiftOut: 'darwin/blueconnect_native/Sources/blueconnect_native/Messages.g.swift',
    kotlinOut: 'android/src/main/kotlin/com/stonygrey/blueconnect_native/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.stonygrey.blueconnect_native'),
    dartPackageName: 'blueconnect_native',
    copyrightHeader: 'pigeons/copyright.txt',
  ),
)
/// The values of the Dart `BlueConnectOptions` that the native scanner and
/// peripherals read. Times are in milliseconds.
class OptionsMessage {
  OptionsMessage({
    required this.serviceUuid,
    required this.rxCharacteristicUuid,
    required this.txCharacteristicUuid,
    required this.manufacturerCompanyId,
    required this.connectTimeoutMillis,
    required this.connectRetryTimeoutMillis,
    required this.retryOnlyWhileAdvertising,
  });

  String serviceUuid;
  String rxCharacteristicUuid;
  String txCharacteristicUuid;
  int manufacturerCompanyId;
  int connectTimeoutMillis;
  int connectRetryTimeoutMillis;
  bool retryOnlyWhileAdvertising;
}

/// What the host's scanner and peripherals support beyond the common
/// interface.
class ScannerInfoMessage {
  ScannerInfoMessage({required this.throughputControl});

  /// True when each peripheral implements `ThroughputControl`.
  bool throughputControl;
}

/// The token key of one registration, as `IdentityKey` holds it.
class IdentityKeyMessage {
  IdentityKeyMessage({required this.deviceId, required this.slot, required this.key});

  String deviceId;
  int slot;
  Uint8List key;
}

enum AddressTypeMessage { publicAddress, randomAddress }

/// The fields CoreBluetooth parsed from a packet, as the Swift
/// `ParsedAdvertisementFields` holds them.
class ParsedFieldsMessage {
  ParsedFieldsMessage({this.manufacturerData, required this.serviceUuids, this.localName, this.txPowerLevel});

  Uint8List? manufacturerData;
  List<String> serviceUuids;
  String? localName;
  int? txPowerLevel;
}

/// The `PacketDetails` of the native library. Each field is null where the
/// platform does not report it.
class PacketDetailsMessage {
  PacketDetailsMessage({
    this.advertisingData,
    this.scanResponse,
    this.joinedRecord,
    this.parsedFields,
    this.isLegacy,
    this.primaryPhy,
    this.secondaryPhy,
    this.txPower,
    required this.reportsTxPower,
    this.addressType,
    this.pduType,
  });

  Uint8List? advertisingData;
  Uint8List? scanResponse;
  Uint8List? joinedRecord;
  ParsedFieldsMessage? parsedFields;
  bool? isLegacy;
  int? primaryPhy;
  int? secondaryPhy;
  int? txPower;
  bool reportsTxPower;
  AddressTypeMessage? addressType;
  String? pduType;
}

/// The native `Advertisement`. Times are milliseconds since the Unix epoch.
class AdvertisementMessage {
  AdvertisementMessage({
    required this.id,
    required this.platformId,
    required this.localName,
    required this.isConnectable,
    required this.isSecured,
    required this.model,
    required this.identityTokens,
    required this.rssiDbm,
    required this.rssiMinDbm,
    required this.rssiMaxDbm,
    required this.timestampMillis,
    this.status,
    this.formatVersion,
    required this.packetCount,
    required this.firstSeenMillis,
    required this.addressSinceMillis,
    required this.addressesSeen,
    this.intervalMillis,
    required this.lowTokenMatches,
    required this.highTokenMatches,
    this.details,
  });

  String id;
  String platformId;
  String localName;
  bool isConnectable;
  bool isSecured;
  int model;
  Uint8List identityTokens;
  int rssiDbm;
  int rssiMinDbm;
  int rssiMaxDbm;
  int timestampMillis;
  int? status;
  int? formatVersion;
  int packetCount;
  int firstSeenMillis;
  int addressSinceMillis;
  int addressesSeen;
  int? intervalMillis;
  bool lowTokenMatches;
  bool highTokenMatches;
  PacketDetailsMessage? details;
}

enum ScanEventTypeMessage { added, updated, expired }

enum ConnectionStateMessage { disconnected, connected }

/// Dart to host. A failed call reports a `PlatformException` whose code is
/// `transport`, `timeout`, `link-security`, or `invalid-operation`, after the
/// exception the native library threw.
@HostApi()
abstract class BlueConnectHostApi {
  /// Creates the scanner with [options] on the first call, and starts
  /// scanning. On Android it first requests the Bluetooth permissions that
  /// have not been granted. Later calls do not change the options.
  @async
  ScannerInfoMessage start(OptionsMessage options);

  /// Gives the scanner the token keys of the app's registrations. The keys are
  /// kept until the scanner is created when it does not exist yet.
  void setIdentityKeys(List<IdentityKeyMessage> keys);

  /// Waits until the device has advertised at or after [sinceMillis].
  /// Returns false when it has not done so within [timeoutMillis].
  @async
  bool seenSince(String id, int sinceMillis, int timeoutMillis);

  /// Creates the peripheral for the device with [id] under [handle], a
  /// number Dart chose. Fails with `invalid-operation` once the device has
  /// left the cache.
  void createPeripheral(int handle, String id);

  /// Connects with the retry policy of the options. Returns the ATT payload
  /// size.
  @async
  int connect(int handle);

  @async
  void disconnect(int handle);

  /// Sends the bytes as ATT values of the payload size, as
  /// `BlePeripheral.write` does.
  @async
  void write(int handle, Uint8List bytes);

  /// Requests a short connection interval, where [ScannerInfoMessage]
  /// reports `throughputControl`.
  void requestHighThroughput(int handle);

  /// Disconnects if connected and releases the peripheral and its handle.
  @async
  void close(int handle);
}

/// Host to Dart. Every call is made on the platform's main thread.
@FlutterApi()
abstract class BlueConnectFlutterApi {
  /// A scan event of the native registry, with the whole advertisement.
  void scanEvent(ScanEventTypeMessage type, AdvertisementMessage advertisement);

  void connectionStateChanged(int handle, ConnectionStateMessage state);

  /// One ATT value the peripheral received, in the order received.
  void received(int handle, Uint8List value);
}
