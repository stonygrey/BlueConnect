// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import 'package:blueconnect/blueconnect.dart';
import 'package:torann/torann.dart';

/// Two cross-wired in-memory peripherals for the loopback tests. [dropped]
/// disconnects a pipe as a device does when it ends the connection.
/// [droppedDuringRead] does the same and fails the read in progress before
/// any state is reported.
final class LoopbackPipe implements BlePeripheral {
  LoopbackPipe._(this.mtu);

  final _inbound = ReceiveQueue();
  final _states = StreamController<ConnectionState>.broadcast(sync: true);
  late LoopbackPipe _peer;
  bool _connected = true;

  /// Whether the pipe was connected when [close] was called; null before the
  /// call.
  bool? connectedAtClose;

  @override
  int mtu;

  @override
  Advertisement get advertisement => Advertisement(
        id: 'pipe',
        platformId: 'pipe',
        localName: 'pipe',
        isConnectable: true,
        isSecured: false,
        identityTokens: Uint8List(0),
        rssi: const Rssi.single(-50),
        timestamp: DateTime.now(),
      );

  @override
  bool get isConnected => _connected;

  @override
  Stream<ConnectionState> get states => _states.stream;

  void dropped() {
    _connected = false;
    _states.add(ConnectionState.disconnected);
  }

  void droppedDuringRead() {
    _connected = false;
    _inbound.close(BleTransportException('disconnected'));
  }

  static (LoopbackPipe, LoopbackPipe) pair({int mtu = 20}) {
    final a = LoopbackPipe._(mtu);
    final b = LoopbackPipe._(mtu);
    a._peer = b;
    b._peer = a;
    return (a, b);
  }

  @override
  Future<void> connect() async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<Uint8List?> read({Duration? timeout}) => _inbound.pop(timeout: timeout);

  @override
  Future<void> write(Uint8List bytes) async {
    // A peripheral sends the bytes of one write as ATT values of [mtu] bytes.
    final size = mtu < 1 ? 1 : mtu;
    for (var offset = 0; offset < bytes.length; offset += size) {
      _peer._inbound.push(bytes.sublist(offset, offset + size < bytes.length ? offset + size : bytes.length));
    }
  }

  @override
  Future<void> close() async {
    connectedAtClose ??= _connected;
    _connected = false;
    _inbound.close(BleTransportException('closed'));
  }
}

/// Answers one request. `raw` is the request as it was received, which an
/// application request needs, because [Request] decodes only the id of one.
/// Each element returned is one encoded response.
typedef Handler = List<Uint8List> Function(Request request, Uint8List raw);

/// A responder on the far end of a [LoopbackPipe]. It runs Torann's
/// responder side of the handshake, XX or IK by the length of message 1, and
/// answers each sealed request through [handler]. It runs on the device,
/// because Torann's Dart API calls native code.
///
/// Before it answers `Close`, it calls [onClose] with the app's end of the
/// pipe. Without [onClose] it disconnects that end, as the firmware ends the
/// connection after `Close`.
final class FakeDevice {
  FakeDevice(this._pipe, this.identity, {Handler? handler, void Function(LoopbackPipe app)? onClose})
      : _handler = handler ?? echoHandler,
        _onClose = onClose ?? ((app) => app.dropped());

  final LoopbackPipe _pipe;
  final LinkIdentity identity;
  final Handler _handler;
  final void Function(LoopbackPipe app) _onClose;
  final List<int> observedHandshakeLengths = [];
  String observedPattern = '';

  /// The payload of XX message 3, which is the single byte or an endorsement.
  Uint8List? observedMessage3Payload;
  bool _stopped = false;
  Future<void>? _serving;

  static Future<FakeDevice> create(LoopbackPipe pipe, {Handler? handler, void Function(LoopbackPipe app)? onClose}) async =>
      FakeDevice(pipe, await LinkIdentity.generate(), handler: handler, onClose: onClose);

  /// Acknowledges the link commands, returns an MCUmgr frame as it was sent,
  /// and answers an application request with the request's own fields, so
  /// that a test reads back what it sent.
  static List<Uint8List> echoHandler(Request request, Uint8List raw) {
    final response = Response()
      ..id = request.id
      ..status = Status.STATUS_OK;
    switch (request.whichOp()) {
      case Request_Op.registerClient:
      case Request_Op.unregisterClient:
      case Request_Op.enroll:
      case Request_Op.close:
        response.ack = AckResponse();
      case Request_Op.mcumgr:
        response.mcumgr = McuMgrResponse()..frame = request.mcumgr.frame;
      case Request_Op.notSet:
        final prefix = (Request()..id = request.id).writeToBuffer().length;
        return [Uint8List.fromList([...response.writeToBuffer(), ...raw.sublist(prefix)])];
    }
    return [response.writeToBuffer()];
  }

  void start() {
    _serving = _serve().catchError((_) {});
  }

  Future<void> stop() async {
    _stopped = true;
    await _pipe.close();
    await _serving;
  }

  Future<void> _serve() async {
    final segments = SegmentLink(_pipe, SecurePeripheral.maxFrame);
    final keyPair = await (await LinkProtocol.xx()).createKeyPair(identity.privateKey);
    try {
      while (!_stopped) {
        final (type, message1) = FrameType.split(await segments.read());
        if (type != FrameType.handshake) continue;
        observedHandshakeLengths.add(message1.length);
        Transport transport;
        if (message1.length == SecureLink.ikHandshakeMessage1Length) {
          observedPattern = 'IK';
          final handshake = await (await LinkProtocol.ik()).createHandshake(initiator: false, prologue: SecureLink.prologue, localStatic: keyPair);
          try {
            final read1 = await handshake.readMessage(message1);
            if (read1.payload.isNotEmpty) throw StateError('IK message 1 payload');
            final write2 = await handshake.writeMessage(SecureLink.handshakePayload);
            observedHandshakeLengths.add(write2.message.length);
            await segments.write(FrameType.bundle(FrameType.handshake, write2.message));
            transport = write2.transport!;
          } finally {
            await handshake.close();
          }
        } else {
          observedPattern = 'XX';
          if (message1.length != SecureLink.handshakeMessage1Length) throw StateError('XX message 1 length');
          final handshake = await (await LinkProtocol.xx()).createHandshake(initiator: false, prologue: SecureLink.prologue, localStatic: keyPair);
          try {
            await handshake.readMessage(message1);
            final write2 = await handshake.writeMessage(SecureLink.handshakePayload);
            observedHandshakeLengths.add(write2.message.length);
            await segments.write(FrameType.bundle(FrameType.handshake, write2.message));
            final (type3, message3) = FrameType.split(await segments.read());
            if (type3 != FrameType.handshake) throw StateError('XX message 3 type');
            observedHandshakeLengths.add(message3.length);
            final read3 = await handshake.readMessage(message3);
            // A device without a CA root accepts a well-formed endorsement
            // and ignores it.
            final empty = read3.payload.isEmpty;
            if (!empty && !ClientEndorsement.isBlob(read3.payload)) throw StateError('XX message 3 payload');
            observedMessage3Payload = read3.payload;
            transport = read3.transport!;
          } finally {
            await handshake.close();
          }
        }
        try {
          while (!_stopped) {
            final (sealedType, sealed) = FrameType.split(await segments.read());
            if (sealedType == FrameType.handshake) break;
            if (sealedType != FrameType.encrypted) continue;
            final plaintext = await transport.readMessage(sealed);
            final request = Request.fromBuffer(plaintext);
            if (request.whichOp() == Request_Op.close) _onClose(_pipe._peer);
            for (final response in _handler(request, plaintext)) {
              await segments.write(FrameType.bundle(FrameType.encrypted, await transport.writeMessage(response)));
            }
          }
        } finally {
          await transport.close();
        }
      }
    } finally {
      await keyPair.close();
    }
  }
}
