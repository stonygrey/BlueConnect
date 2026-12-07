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
  const AdvertisedState(this.isSecured, this.identityTokens, {this.model = 0, this.status = 0, this.formatVersion});

  /// Bit 0 or 1 of the status byte: at least one tier is pinned.
  final bool isSecured;

  /// Bits 7 to 5 of the status byte: the model code, 0 to 7. 0 means that the
  /// device states no model.
  final int model;

  /// The two identity tokens, low slot then high. Empty unless the format
  /// version is [BlueConnectConstants.advertisementFormatVersion].
  final Uint8List identityTokens;

  /// The status byte as advertised.
  final int status;

  /// The byte after the status byte; null when the manufacturer data ends
  /// after the status byte.
  final int? formatVersion;

  /// Bits 4 to 2 of [status], which the firmware sends as 0.
  int get reserved => AdvertisedStatus.reserved(status);

  /// Bit 0 of [status]: a client key is pinned in the low slot.
  bool get lowPinned => AdvertisedStatus.lowPinned(status);

  /// Bit 1 of [status]: a client key is pinned in the high slot.
  bool get highPinned => AdvertisedStatus.highPinned(status);

  /// Parses the bytes that follow the company id. Returns null when there is
  /// no status byte.
  static AdvertisedState? parse(List<int> payload) {
    if (payload.isEmpty) return null;
    const tokensLength = 2 * BlueConnectConstants.identityTokenLength;
    final status = payload[0] & 0xFF;
    final hasTokens =
        payload.length >= 2 + tokensLength && payload[1] == BlueConnectConstants.advertisementFormatVersion;
    return AdvertisedState(
      status & BlueConnectConstants.securedStatusMask != 0,
      hasTokens ? Uint8List.fromList(payload.sublist(2, 2 + tokensLength)) : Uint8List(0),
      model: AdvertisedStatus.model(status),
      status: status,
      formatVersion: payload.length >= 2 ? payload[1] & 0xFF : null,
    );
  }
}

/// The fields of the status byte, the first byte after the company id.
abstract final class AdvertisedStatus {
  /// Bits 7 to 5: the model code.
  static int model(int status) => (status & 0xFF) >> BlueConnectConstants.modelStatusShift;

  /// Bits 4 to 2, reserved.
  static int reserved(int status) => (status >> 2) & 0x07;

  /// Bit 0: the low slot has a client key pinned.
  static bool lowPinned(int status) => status & BlueConnectConstants.lowPrivilegeRegisteredFlag != 0;

  /// Bit 1: the high slot has a client key pinned.
  static bool highPinned(int status) => status & BlueConnectConstants.highPrivilegeRegisteredFlag != 0;
}

/// The address type a platform reports for an advertiser.
enum AddressType { public, random }

/// The fields of one advertisement as a platform reports them when it parses
/// the packet itself and gives no bytes, as CoreBluetooth does. Each field is
/// null or empty when the packet did not carry it.
final class ParsedAdvertisementFields {
  const ParsedAdvertisementFields({this.manufacturerData, this.serviceUuids = const [], this.localName, this.txPowerLevel});

  /// The manufacturer specific data, starting with the little-endian company
  /// id.
  final Uint8List? manufacturerData;

  /// The advertised service UUIDs, in the platform's string form.
  final List<String> serviceUuids;
  final String? localName;

  /// The TX Power Level structure (AD type 0x0A), in dBm.
  final int? txPowerLevel;
}

/// What the native backend reports about one packet beyond the fields every
/// backend has. Each field is null where the platform does not report it.
final class PacketDetails {
  const PacketDetails({
    this.advertisingData,
    this.scanResponse,
    this.joinedRecord,
    this.parsedFields,
    this.isLegacy,
    this.primaryPhy,
    this.secondaryPhy,
    this.txPower,
    this.reportsTxPower = false,
    this.addressType,
    this.pduType,
  });

  /// The advertising data bytes, when the platform gives them apart from the
  /// scan response.
  final Uint8List? advertisingData;

  /// The scan response bytes, when the platform gives them apart from the
  /// advertising data.
  final Uint8List? scanResponse;

  /// The advertising data followed by the scan response, when the platform
  /// gives the two as one record and the native backend could not find the
  /// boundary.
  final Uint8List? joinedRecord;

  /// The fields the platform parsed, when it gives no bytes.
  final ParsedAdvertisementFields? parsedFields;

  /// True for a legacy advertising PDU, false for an extended one.
  final bool? isLegacy;

  /// 1 for LE 1M, 2 for LE 2M, 3 for LE Coded.
  final int? primaryPhy;

  /// The secondary PHY of an extended advertisement, coded as [primaryPhy].
  final int? secondaryPhy;

  /// The TX power the controller reported for the packet, in dBm.
  final int? txPower;

  /// True when the platform reports the controller's TX power, so that a
  /// null [txPower] means the device did not send it.
  final bool reportsTxPower;
  final AddressType? addressType;

  /// The PDU type, such as "ADV_IND", where the platform reports it.
  final String? pduType;
}

/// One scanned device as last seen. A value snapshot: the scanner publishes a
/// new one on every packet.
final class Advertisement {
  Advertisement({
    required this.id,
    required this.platformId,
    required this.localName,
    required this.isConnectable,
    required this.isSecured,
    this.model = 0,
    required this.identityTokens,
    required this.rssi,
    required this.timestamp,
    this.status,
    this.formatVersion,
    this.packetCount = 1,
    DateTime? firstSeen,
    DateTime? addressSince,
    this.addressesSeen = 1,
    this.interval,
    this.lowTokenMatches = false,
    this.highTokenMatches = false,
    this.details,
  }) : firstSeen = firstSeen ?? timestamp,
       addressSince = addressSince ?? timestamp;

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

  /// The model code the device advertises, 0 to 7. 0 means that the device
  /// states no model. The firmware build sets the code, and the application
  /// gives each code its meaning. Every unit of a model sends the same code.
  final int model;

  /// The advertised identity tokens, low slot then high; empty when the
  /// advertisement carries none.
  final Uint8List identityTokens;
  final Rssi rssi;
  final DateTime timestamp;

  /// The status byte of the last packet that had the manufacturer data. Null
  /// on Apple platforms until such a packet arrives; Android reports 0 then.
  final int? status;

  /// The format version of the last packet that had the manufacturer data.
  final int? formatVersion;

  /// The packets merged into this entry since it was created.
  final int packetCount;

  /// The time of the entry's first packet.
  final DateTime firstSeen;

  /// The time of the first packet at the current [platformId].
  final DateTime addressSince;

  /// The distinct platform ids seen under this entry since it was created.
  final int addressesSeen;

  /// The advertising interval: the median of the last 32 gaps between
  /// advertising events that are shorter than 1.5 times the gap one eighth of
  /// the way up the sorted gaps; null until a second advertising event.
  final Duration? interval;

  /// True when one of the scanner's identity keys for [id] verifies the token
  /// in the low slot.
  final bool lowTokenMatches;

  /// True when one of the scanner's identity keys for [id] verifies the token
  /// in the high slot.
  final bool highTokenMatches;

  /// What the backend reported about the last packet that supplied any
  /// details; null when it reported none.
  final PacketDetails? details;
}
