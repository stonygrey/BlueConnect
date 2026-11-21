// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const deviceId = 'DEVICE';
  const low = 0;
  const high = 1;
  const firstAddress = 'AA:AA:AA:AA:AA:01';
  const secondAddress = 'AA:AA:AA:AA:AA:02';
  final lowKey = Uint8List.fromList(List.generate(32, (i) => i + 1));
  final highKey = Uint8List.fromList(List.generate(32, (i) => i + 101));
  late AdvertisementRegistry registry;

  setUp(() => registry = AdvertisementRegistry(minDbm: -127, maxDbm: 20));
  tearDown(() => registry.close());

  // The identity tokens a device would advertise: a valid token in each slot
  // a key is given for, and zeros in the other.
  Uint8List tokens({Uint8List? low, Uint8List? high, required int nonce}) {
    final n = Uint8List.fromList([nonce, 0, 0, 0]);
    final empty = Uint8List(BlueConnectConstants.identityTokenLength);
    return Uint8List.fromList([
      ...(low == null ? empty : AdvertisingIdentity.createToken(low, n)),
      ...(high == null ? empty : AdvertisingIdentity.createToken(high, n)),
    ]);
  }

  // Does what a backend does with one packet from an address, with
  // manufacturer data when tokens are given. Returns the id the packet was
  // filed under.
  String receive(String platformId, Uint8List? tokens) {
    final state = tokens == null ? null : AdvertisedState(true, tokens);
    final id = registry.identify(platformId, state);
    registry.observe(id: id, platformId: platformId, localName: 'fake', isConnectable: true, state: state, dbm: -50);
    return id;
  }

  test('a recognized device keeps its entry across an address change', () async {
    registry.identityKeys = [IdentityKey(deviceId, high, highKey)];
    final types = <ScanEventType>[];
    final subscription = registry.events.listen((e) => types.add(e.type));

    receive(firstAddress, tokens(high: highKey, nonce: 1));
    receive(secondAddress, tokens(high: highKey, nonce: 2));
    await Future<void>.delayed(Duration.zero);
    await subscription.cancel();

    final entry = registry.peripherals.single;
    expect(entry.id, deviceId);
    expect(entry.platformId, secondAddress);
    expect(types, [ScanEventType.added, ScanEventType.updated]);
  });

  test('an unrecognized device is keyed by its address', () {
    registry.identityKeys = [IdentityKey(deviceId, high, highKey)];

    receive(firstAddress, tokens(high: lowKey, nonce: 1));
    receive(secondAddress, tokens(high: lowKey, nonce: 2));

    expect(registry.peripherals.map((a) => a.id).toList()..sort(), [firstAddress, secondAddress]);
  });

  test('a packet without tokens goes to the device recognized at its address', () {
    registry.identityKeys = [IdentityKey(deviceId, low, lowKey)];
    receive(firstAddress, tokens(low: lowKey, nonce: 1));

    final id = receive(firstAddress, null);

    expect(id, deviceId);
    expect(registry.peripherals.single.identityTokens, isNotEmpty);
  });

  test('clearing the key returns the device to its address', () {
    registry.identityKeys = [IdentityKey(deviceId, high, highKey)];
    receive(firstAddress, tokens(high: highKey, nonce: 1));

    registry.identityKeys = const [];
    receive(firstAddress, tokens(high: highKey, nonce: 1));

    expect(registry.peripherals.map((a) => a.id), [firstAddress]);
  });

  test('setting the key moves the device to its id', () {
    receive(firstAddress, tokens(high: highKey, nonce: 1));

    registry.identityKeys = [IdentityKey(deviceId, high, highKey)];
    receive(firstAddress, tokens(high: highKey, nonce: 1));

    expect(registry.peripherals.map((a) => a.id), [deviceId]);
  });

  test('without keys the id is the platform id', () {
    expect(receive(firstAddress, tokens(high: highKey, nonce: 1)), firstAddress);
  });

  // This is what a connect attempt reads.
  test('current follows the device to the new address', () {
    registry.identityKeys = [IdentityKey(deviceId, high, highKey)];
    final id = receive(firstAddress, tokens(high: highKey, nonce: 1));

    receive(secondAddress, tokens(high: highKey, nonce: 2));

    expect(registry.current(id)?.platformId, secondAddress);
  });

  test('a device is recognized by either slot, and only in the slot its key was given for', () {
    registry.identityKeys = [IdentityKey(deviceId, low, lowKey), IdentityKey(deviceId, high, highKey)];

    expect(receive('AA:AA:AA:AA:AA:01', tokens(low: lowKey, nonce: 1)), deviceId);
    expect(receive('AA:AA:AA:AA:AA:02', tokens(high: highKey, nonce: 1)), deviceId);
    expect(receive('AA:AA:AA:AA:AA:03', tokens(low: highKey, high: lowKey, nonce: 1)), 'AA:AA:AA:AA:AA:03');
  });

  test('two paired devices keep their own ids', () {
    registry.identityKeys = [IdentityKey('FIRST', high, highKey), IdentityKey('SECOND', high, lowKey)];

    expect(receive(firstAddress, tokens(high: highKey, nonce: 1)), 'FIRST');
    expect(receive(secondAddress, tokens(high: lowKey, nonce: 1)), 'SECOND');
    expect(registry.peripherals.length, 2);
  });

  test('seenSince waits for the next advertisement', () async {
    receive(firstAddress, null);
    final now = DateTime.now();
    const short = Duration(milliseconds: 50);

    expect(await registry.seenSince(firstAddress, now.subtract(const Duration(seconds: 1)), short), isTrue);
    expect(await registry.seenSince(firstAddress, now.add(const Duration(seconds: 1)), short), isFalse);

    final later = registry.seenSince(firstAddress, now.add(const Duration(seconds: 1)), const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    receive(firstAddress, null);
    expect(await later, isTrue);
  });
}
