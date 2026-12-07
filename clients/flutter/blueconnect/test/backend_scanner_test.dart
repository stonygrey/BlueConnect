// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:blueconnect_native/blueconnect_native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'product_bytes.dart';

/// The plugin's host interface, answering as the native side would and
/// recording each call.
final class FakeHost extends BlueConnectHostApi {
  FakeHost({this.throughputControl = true});

  final bool throughputControl;
  final calls = <String>[];
  OptionsMessage? options;
  List<IdentityKeyMessage> keys = const [];
  Object? connectError;
  final written = <Uint8List>[];

  @override
  Future<ScannerInfoMessage> start(OptionsMessage options) async {
    this.options = options;
    calls.add('start');
    return ScannerInfoMessage(throughputControl: throughputControl);
  }

  @override
  Future<void> setIdentityKeys(List<IdentityKeyMessage> keys) async => this.keys = keys;

  @override
  Future<bool> seenSince(String id, int sinceMillis, int timeoutMillis) async {
    calls.add('seenSince $id $timeoutMillis');
    return false;
  }

  @override
  Future<void> createPeripheral(int handle, String id) async => calls.add('create $handle $id');

  @override
  Future<int> connect(int handle) async {
    calls.add('connect $handle');
    if (connectError case final error?) throw error;
    return 244;
  }

  @override
  Future<void> disconnect(int handle) async => calls.add('disconnect $handle');

  @override
  Future<void> write(int handle, Uint8List bytes) async => written.add(bytes);

  @override
  Future<void> requestHighThroughput(int handle) async => calls.add('throughput $handle');

  @override
  Future<void> close(int handle) async => calls.add('close $handle');
}

AdvertisementMessage message({String id = 'AABBCCDDEEFF0011', int timestampMillis = 1000000, PacketDetailsMessage? details}) =>
    AdvertisementMessage(
      id: id,
      platformId: '5C:3A:91:E2:0B:47',
      localName: ProductConstants.deviceName,
      isConnectable: true,
      isSecured: true,
      model: 1,
      identityTokens: Uint8List.fromList(List.generate(16, (i) => i)),
      rssiDbm: -56,
      rssiMinDbm: -71,
      rssiMaxDbm: -49,
      timestampMillis: timestampMillis,
      status: 0x23,
      formatVersion: 1,
      packetCount: 12,
      firstSeenMillis: timestampMillis - 5000,
      addressSinceMillis: timestampMillis - 2000,
      addressesSeen: 2,
      intervalMillis: 105,
      lowTokenMatches: true,
      highTokenMatches: false,
      details: details,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('start sends the options, and the peripherals control throughput when the host says so', () async {
    final host = FakeHost();
    final scanner = BackendScanner(host: host);

    await scanner.start();
    scanner.scanEvent(ScanEventTypeMessage.added, message());

    expect(scanner.isScanning, isTrue);
    expect(host.options!.serviceUuid, BlueConnectConstants.linkServiceUuid);
    expect(host.options!.connectTimeoutMillis, 15000);
    expect(scanner.createPeripheral(scanner.peripherals.single), isA<ThroughputControl>());
  });

  test('a peripheral does not control throughput when the host reports that it cannot', () async {
    final scanner = BackendScanner(host: FakeHost(throughputControl: false));

    await scanner.start();
    scanner.scanEvent(ScanEventTypeMessage.added, message());

    expect(scanner.createPeripheral(scanner.peripherals.single), isNot(isA<ThroughputControl>()));
  });

  test('scan events fill and empty the cache, and every field crosses whole', () async {
    final scanner = BackendScanner(host: FakeHost());
    final events = <ScanEvent>[];
    scanner.events.listen(events.add);

    scanner.scanEvent(
      ScanEventTypeMessage.added,
      message(
        details: PacketDetailsMessage(
          advertisingData: Uint8List.fromList([2, 1, 6]),
          scanResponse: Uint8List.fromList([3, 9, 0x41, 0x42]),
          isLegacy: true,
          primaryPhy: 1,
          txPower: -8,
          reportsTxPower: true,
          addressType: AddressTypeMessage.randomAddress,
        ),
      ),
    );
    final a = scanner.current('AABBCCDDEEFF0011')!;

    expect(a.platformId, '5C:3A:91:E2:0B:47');
    expect(a.rssi.minDbm, -71);
    expect(a.status, 0x23);
    expect(a.interval, const Duration(milliseconds: 105));
    expect(a.firstSeen, DateTime.fromMillisecondsSinceEpoch(995000));
    expect(a.addressSince, DateTime.fromMillisecondsSinceEpoch(998000));
    expect(a.lowTokenMatches, isTrue);
    expect(a.details!.scanResponse, [3, 9, 0x41, 0x42]);
    expect(a.details!.txPower, -8);
    expect(a.details!.reportsTxPower, isTrue);
    expect(a.details!.addressType, AddressType.random);
    expect(scanner.lastSeen(a.id), DateTime.fromMillisecondsSinceEpoch(1000000));

    scanner.scanEvent(ScanEventTypeMessage.expired, message());
    await Future<void>.delayed(Duration.zero);

    expect(scanner.peripherals, isEmpty);
    expect(events.map((e) => e.type), [ScanEventType.added, ScanEventType.expired]);
  });

  test('parsed fields cross whole', () {
    final scanner = BackendScanner(host: FakeHost());
    const manufacturerData = [...companyIdBytes, 0x23];

    scanner.scanEvent(
      ScanEventTypeMessage.added,
      message(
        details: PacketDetailsMessage(
          parsedFields: ParsedFieldsMessage(
            manufacturerData: Uint8List.fromList(manufacturerData),
            serviceUuids: [BlueConnectConstants.linkServiceUuid],
            localName: '7030',
            txPowerLevel: 0,
          ),
          reportsTxPower: false,
        ),
      ),
    );
    final fields = scanner.peripherals.single.details!.parsedFields!;

    expect(fields.manufacturerData, manufacturerData);
    expect(fields.serviceUuids, [BlueConnectConstants.linkServiceUuid]);
    expect(fields.localName, '7030');
    expect(fields.txPowerLevel, 0);
  });

  test('identity keys go to the host and stay readable', () async {
    final host = FakeHost();
    final scanner = BackendScanner(host: host);
    final key = IdentityKey('AABBCCDDEEFF0011', 1, Uint8List(32));

    scanner.identityKeys = [key];
    await Future<void>.delayed(Duration.zero);

    expect(scanner.identityKeys.single.slot, 1);
    expect(host.keys.single.deviceId, 'AABBCCDDEEFF0011');
    expect(host.keys.single.slot, 1);
  });

  test('seenSince answers from the cache, and asks the host otherwise', () async {
    final host = FakeHost();
    final scanner = BackendScanner(host: host);
    scanner.scanEvent(ScanEventTypeMessage.added, message());

    expect(await scanner.seenSince('AABBCCDDEEFF0011', DateTime.fromMillisecondsSinceEpoch(999000), const Duration(seconds: 3)), isTrue);
    expect(host.calls, isEmpty);
    expect(await scanner.seenSince('AABBCCDDEEFF0011', DateTime.fromMillisecondsSinceEpoch(1001000), const Duration(seconds: 3)), isFalse);
    expect(host.calls, ['seenSince AABBCCDDEEFF0011 3000']);
  });

  test('createPeripheral refuses a device that has left the cache', () {
    final scanner = BackendScanner(host: FakeHost());
    scanner.scanEvent(ScanEventTypeMessage.added, message());
    final advertisement = scanner.peripherals.single;
    scanner.scanEvent(ScanEventTypeMessage.expired, message());

    expect(() => scanner.createPeripheral(advertisement), throwsStateError);
  });

  test('a peripheral connects, writes, receives in order, and closes under its handle', () async {
    final host = FakeHost();
    final scanner = BackendScanner(host: host);
    await scanner.start();
    scanner.scanEvent(ScanEventTypeMessage.added, message());
    final peripheral = scanner.createPeripheral(scanner.peripherals.single);

    await peripheral.connect();
    await peripheral.write(Uint8List.fromList([1, 2, 3]));
    scanner.received(1, Uint8List.fromList([7]));
    scanner.received(1, Uint8List.fromList([8]));
    await (peripheral as ThroughputControl).requestHighThroughput();

    expect(peripheral.isConnected, isTrue);
    expect(peripheral.mtu, 244);
    expect(host.written.single, [1, 2, 3]);
    expect(await peripheral.read(), [7]);
    expect(await peripheral.read(), [8]);
    expect(await peripheral.read(timeout: const Duration(milliseconds: 10)), isNull);

    await peripheral.close();

    expect(host.calls, ['start', 'create 1 AABBCCDDEEFF0011', 'connect 1', 'throughput 1', 'close 1']);
    expect(peripheral.isConnected, isFalse);
    expect(() => peripheral.read(), throwsA(isA<BleTransportException>()));
  });

  test('a disconnect the app did not ask for fails the pending read', () async {
    final scanner = BackendScanner(host: FakeHost());
    scanner.scanEvent(ScanEventTypeMessage.added, message());
    final peripheral = scanner.createPeripheral(scanner.peripherals.single);
    final states = <ConnectionState>[];
    peripheral.states.listen(states.add);
    await peripheral.connect();
    scanner.connectionStateChanged(1, ConnectionStateMessage.connected);

    final pending = peripheral.read();
    scanner.connectionStateChanged(1, ConnectionStateMessage.disconnected);

    await expectLater(pending, throwsA(isA<BleTransportException>()));
    await Future<void>.delayed(Duration.zero);
    expect(peripheral.isConnected, isFalse);
    expect(states, [ConnectionState.connected, ConnectionState.disconnected]);
  });

  test('a disconnect the app asked for leaves reads open', () async {
    final host = FakeHost();
    final scanner = BackendScanner(host: host);
    scanner.scanEvent(ScanEventTypeMessage.added, message());
    final peripheral = scanner.createPeripheral(scanner.peripherals.single);
    await peripheral.connect();

    await peripheral.disconnect();
    scanner.connectionStateChanged(1, ConnectionStateMessage.disconnected);

    expect(host.calls.last, 'disconnect 1');
    expect(await peripheral.read(timeout: const Duration(milliseconds: 10)), isNull);
  });

  test('the host error codes become the library exceptions', () async {
    final host = FakeHost();
    final scanner = BackendScanner(host: host);
    scanner.scanEvent(ScanEventTypeMessage.added, message());
    final peripheral = scanner.createPeripheral(scanner.peripherals.single);

    host.connectError = PlatformException(code: 'timeout', message: 'Connecting to ${ProductConstants.deviceName} did not succeed within 30s');
    await expectLater(peripheral.connect(), throwsA(isA<BleTimeoutException>()));
    host.connectError = PlatformException(code: 'transport', message: 'Peripheral disconnected: GATT status 133');
    await expectLater(
      peripheral.connect(),
      throwsA(isA<BleTransportException>().having((e) => e.message, 'message', 'Peripheral disconnected: GATT status 133')),
    );
    host.connectError = PlatformException(code: 'invalid-operation', message: 'The peripheral has been closed.');
    await expectLater(peripheral.connect(), throwsStateError);
  });
}
