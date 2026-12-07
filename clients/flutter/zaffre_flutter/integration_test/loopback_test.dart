// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:zaffre_flutter/domain/application_commands.dart';

import 'fake_device.dart';

Uint8List payload(int length) => Uint8List.fromList(List.generate(length, (i) => i & 0xFF));

/// The initiator against Torann's responder over the loopback pipe, on the
/// device, where the Torann plugin is available.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  IoLog.sink = (_) {};

  testWidgets('unpinned initiator runs XX and learns the device key', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev);
    device.start();
    final link = SecureLink(app, SecurePeripheral.maxFrame, LinkSecurity(await LinkIdentity.generate(), null));
    await link.establish();
    expect(link.remoteStaticKey, device.identity.publicKey);
    await link.send((Request()
          ..id = 1
          ..unregisterClient = UnregisterRequest())
        .writeToBuffer());
    await link.receive();
    expect(device.observedPattern, 'XX');
    expect(device.observedHandshakeLengths, [32, 96, 64]);
    await link.close();
    await device.stop();
  });

  testWidgets('an endorsement is sent in XX message 3', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev);
    device.start();
    final identity = await LinkIdentity.generate();
    final blob = Uint8List.fromList([ClientEndorsement.version, ...identity.publicKey, ...List.filled(ClientEndorsement.signatureLength, 0xA5)]);
    final link = SecureLink(app, SecurePeripheral.maxFrame, LinkSecurity(identity, null, blob));
    await link.establish();
    await link.send((Request()
          ..id = 1
          ..unregisterClient = UnregisterRequest())
        .writeToBuffer());
    await link.receive();
    expect(device.observedMessage3Payload, blob);
    expect(device.observedHandshakeLengths, [32, 96, SecureLink.handshakeMessage3EndorsedLength]);
    await link.close();
    await device.stop();
  });

  testWidgets('a pinned initiator does not send its endorsement', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev);
    device.start();
    final identity = await LinkIdentity.generate();
    final blob = Uint8List.fromList([ClientEndorsement.version, ...identity.publicKey, ...List.filled(ClientEndorsement.signatureLength, 0xA5)]);
    final link = SecureLink(app, SecurePeripheral.maxFrame, LinkSecurity(identity, device.identity.publicKey, blob));
    await link.establish();
    expect(device.observedHandshakeLengths, [96, 48]);
    expect(device.observedMessage3Payload, isNull);
    await link.close();
    await device.stop();
  });

  testWidgets('pinned initiator runs IK', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev);
    device.start();
    final link = SecureLink(app, SecurePeripheral.maxFrame, LinkSecurity(await LinkIdentity.generate(), device.identity.publicKey));
    await link.establish();
    expect(link.remoteStaticKey, device.identity.publicKey);
    expect(device.observedPattern, 'IK');
    expect(device.observedHandshakeLengths, [96, 48]);
    await link.close();
    await device.stop();
  });

  testWidgets('an MCUmgr frame round trips through the secure link', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev);
    device.start();
    final peripheral = SecurePeripheral(app, const BlueConnectOptions(), LinkSecurity(await LinkIdentity.generate(), null));
    expect(await peripheral.mcuMgr(payload(1536)), payload(1536));
    expect(peripheral.remoteStaticKey, device.identity.publicKey);
    await peripheral.close();
    await device.stop();
  });

  testWidgets('establish runs the handshake before a command', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev);
    device.start();
    final peripheral = SecurePeripheral(app, const BlueConnectOptions(), LinkSecurity(await LinkIdentity.generate(), null));
    await peripheral.establish();
    expect(peripheral.remoteStaticKey, device.identity.publicKey);
    await peripheral.close();
    await device.stop();
  });

  testWidgets('status other than OK becomes CommandException', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev, handler: (request, _) => [
          (Response()
                ..id = request.id
                ..status = Status.STATUS_PERMISSION_DENIED
                ..detail = 'high privilege required')
              .writeToBuffer(),
        ]);
    device.start();
    final peripheral = SecurePeripheral(app, const BlueConnectOptions(), LinkSecurity(await LinkIdentity.generate(), null));
    await expectLater(
      peripheral.getAdvertisingInterval(),
      throwsA(isA<CommandException>()
          .having((e) => e.status, 'status', Status.STATUS_PERMISSION_DENIED)
          .having((e) => e.message, 'message', 'The device rejected the request: STATUS_PERMISSION_DENIED (high privilege required)')),
    );
    await peripheral.close();
    await device.stop();
  });

  testWidgets('stale responses are dropped and ids increment', (_) async {
    final seen = <int>[];
    Uint8List reply(int id, String frame) => (Response()
          ..id = id
          ..status = Status.STATUS_OK
          ..mcumgr = (McuMgrResponse()..frame = frame.codeUnits))
        .writeToBuffer();
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev, handler: (request, _) {
      seen.add(request.id);
      return [reply(request.id + 100, 'stale'), reply(request.id, 'real')];
    });
    device.start();
    final peripheral = SecurePeripheral(app, const BlueConnectOptions(), LinkSecurity(await LinkIdentity.generate(), null));
    final frame = Uint8List.fromList([0]);
    expect(await peripheral.mcuMgr(frame), 'real'.codeUnits);
    expect(await peripheral.mcuMgr(frame), 'real'.codeUnits);
    expect(seen, [1, 2]);
    await peripheral.close();
    await device.stop();
  });

  testWidgets('a result of the wrong type is a transport error', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev, handler: (request, _) => [
          (Response()
                ..id = request.id
                ..status = Status.STATUS_OK
                ..ack = AckResponse())
              .writeToBuffer(),
        ]);
    device.start();
    final peripheral = SecurePeripheral(app, const BlueConnectOptions(), LinkSecurity(await LinkIdentity.generate(), null));
    await expectLater(
      peripheral.mcuMgr(Uint8List.fromList([0])),
      throwsA(isA<BleTransportException>().having((e) => e.message, 'message', contains('where mcumgr was expected'))),
    );
    await peripheral.close();
    await device.stop();
  });

  testWidgets('a silent device times the command out', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev, handler: (_, _) => []);
    device.start();
    final peripheral = SecurePeripheral(app, const BlueConnectOptions(commandTimeout: Duration(milliseconds: 300)), LinkSecurity(await LinkIdentity.generate(), null));
    await expectLater(peripheral.unregister(), throwsA(isA<BleTimeoutException>().having((e) => e.message, 'message', contains('timed out after 0s'))));
    await peripheral.close();
    await device.stop();
  });

  testWidgets('register returns the device key', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev);
    device.start();
    final peripheral = SecurePeripheral(app, const BlueConnectOptions(), LinkSecurity(await LinkIdentity.generate(), null));
    expect(await peripheral.register(PrivilegeLevel.high), device.identity.publicKey);
    await peripheral.close();
    await device.stop();
  });

  /// A session whose device answers `Close` through [handler], and calls
  /// [onClose] with the app's end of the pipe before it answers. [seen]
  /// receives the command of every request.
  Future<(SecurePeripheral, FakeDevice, LoopbackPipe)> closingPair(
    List<Request_Op> seen, {
    Handler handler = FakeDevice.echoHandler,
    required void Function(LoopbackPipe app) onClose,
  }) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev, onClose: onClose, handler: (request, raw) {
      seen.add(request.whichOp());
      return handler(request, raw);
    });
    device.start();
    return (SecurePeripheral(app, const BlueConnectOptions(), LinkSecurity(await LinkIdentity.generate(), null)), device, app);
  }

  Future<Duration> timeClose(SecurePeripheral peripheral) async {
    final stopwatch = Stopwatch()..start();
    await peripheral.close();
    return stopwatch.elapsed;
  }

  testWidgets('close sends Close last and returns when the device disconnects', (_) async {
    final seen = <Request_Op>[];
    final (peripheral, device, pipe) = await closingPair(seen, onClose: (app) => app.dropped());
    await peripheral.unregister();
    final elapsed = await timeClose(peripheral);
    expect(seen, [Request_Op.unregisterClient, Request_Op.close]);
    // The device had disconnected, so the pipe was not connected when it was closed.
    expect(pipe.connectedAtClose, isFalse);
    expect(elapsed, lessThan(SecurePeripheral.closeTimeout));
    await device.stop();
  });

  testWidgets('close returns when the disconnection fails the request', (_) async {
    final seen = <Request_Op>[];
    final (peripheral, device, pipe) = await closingPair(seen, onClose: (app) => app.droppedDuringRead());
    await peripheral.establish();
    final elapsed = await timeClose(peripheral);
    expect(pipe.connectedAtClose, isFalse);
    expect(elapsed, lessThan(SecurePeripheral.closeTimeout));
    await device.stop();
  });

  testWidgets('close does not wait when the device refuses Close', (_) async {
    final seen = <Request_Op>[];
    final (peripheral, device, pipe) = await closingPair(
      seen,
      handler: (request, _) => [
        (Response()
              ..id = request.id
              ..status = Status.STATUS_UNKNOWN_OP)
            .writeToBuffer(),
      ],
      onClose: (_) {},
    );
    await peripheral.establish();
    final elapsed = await timeClose(peripheral);
    expect(seen, [Request_Op.close]);
    expect(pipe.connectedAtClose, isTrue);
    expect(elapsed, lessThan(SecurePeripheral.closeTimeout));
    await device.stop();
  });

  testWidgets('close waits for the timeout when the device stays connected', (_) async {
    final seen = <Request_Op>[];
    final (peripheral, device, pipe) = await closingPair(seen, onClose: (_) {});
    await peripheral.establish();
    final elapsed = await timeClose(peripheral);
    expect(pipe.connectedAtClose, isTrue);
    expect(elapsed, greaterThanOrEqualTo(SecurePeripheral.closeTimeout));
    await device.stop();
  });

  testWidgets('close sends nothing before the handshake', (_) async {
    final seen = <Request_Op>[];
    final (peripheral, device, pipe) = await closingPair(seen, onClose: (_) {});
    await peripheral.close();
    expect(pipe.connectedAtClose, isTrue);
    expect(seen, isEmpty);
    expect(device.observedHandshakeLengths, isEmpty);
    await device.stop();
  });

  /// The `message` lines of sealed frames and the `plain` lines, which are
  /// the lines of the requests and responses. The fake device's
  /// `SegmentLink` logs to the same stream, and it logs `segment` lines only.
  List<String> exchanged(List<IoLine> lines) =>
      [for (final line in lines) if (line.text.contains(' plain ') || line.text.contains(' type=02 ')) line.text];

  testWidgets('a session created with logPlaintext logs each request and response', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev);
    device.start();
    final lines = <IoLine>[];
    final listening = IoLog.lines.listen(lines.add);
    final peripheral = SecurePeripheral(app, const BlueConnectOptions(logPlaintext: true), LinkSecurity(await LinkIdentity.generate(), null));
    // Field 4 of an application request, holding two bytes.
    final request = Uint8List.fromList([0x22, 0x02, 0x68, 0x69]);
    final reply = await peripheral.send(request);
    await pumpEventQueue();
    await listening.cancel();

    // The request id 1 is in front of the request.
    final sent = Uint8List.fromList([0x08, 0x01, ...request]);
    final texts = exchanged(lines);
    expect(texts, hasLength(4));
    expect(texts[0], IoLog.plain('write', sent));
    expect(texts[1], startsWith('_BLE_IO message write type=02 len=${1 + sent.length + LinkProtocol.tagLength} '));
    expect(texts[2], startsWith('_BLE_IO message read type=02 len=${1 + reply.length + LinkProtocol.tagLength} '));
    expect(texts[3], IoLog.plain('read', reply));
    // The sealed frame does not hold the request as it was sent.
    expect(texts[1], isNot(contains(IoLog.hex(sent))));

    // The handshake has message lines and no plain line. A write is logged
    // as plain, message, segment, and a read as segment, message, plain.
    final all = [for (final line in lines) line.text];
    expect(all.where((text) => text.contains(' message ') && text.contains(' type=01 ')), hasLength(3));
    expect(all.where((text) => text.contains(' plain ')), hasLength(2));
    expect(all[all.indexOf(texts[1]) + 1], startsWith('_BLE_IO segment write '));
    expect(all[all.indexOf(texts[2]) - 1], startsWith('_BLE_IO segment read '));
    await peripheral.close();
    await device.stop();
  });

  testWidgets('a session created with logPlaintext false logs no plain line', (_) async {
    final (app, dev) = LoopbackPipe.pair();
    final device = await FakeDevice.create(dev);
    device.start();
    final lines = <IoLine>[];
    final listening = IoLog.lines.listen(lines.add);
    final peripheral = SecurePeripheral(app, const BlueConnectOptions(logPlaintext: false), LinkSecurity(await LinkIdentity.generate(), null));
    await peripheral.send(Uint8List.fromList([0x22, 0x02, 0x68, 0x69]));
    await peripheral.unregister();
    await pumpEventQueue();
    await listening.cancel();

    final texts = exchanged(lines);
    expect(texts, hasLength(4));
    expect(texts, everyElement(contains(' message ')));
    await peripheral.close();
    await device.stop();
  });
}
