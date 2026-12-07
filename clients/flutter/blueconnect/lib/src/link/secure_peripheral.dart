// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import 'package:protobuf/protobuf.dart';

import '../abstractions/ble_peripheral.dart';
import '../abstractions/blueconnect_options.dart';
import '../abstractions/exceptions.dart';
import '../core/async_gate.dart';
import '../core/io_log.dart';
import '../generated/link.pb.dart';
import '../secure/link_protocol.dart';
import '../secure/secure_link.dart';

/// The privilege tier a registration grants. `Privilege` itself is the generated
/// protobuf enum, so the API name carries a suffix.
enum PrivilegeLevel {
  low(Privilege.PRIVILEGE_LOW),
  high(Privilege.PRIVILEGE_HIGH);

  const PrivilegeLevel(this.proto);

  final Privilege proto;
}

/// The device answered a command with a status other than OK.
final class CommandException extends BlueConnectException {
  CommandException(this.status, String? detail)
      : detail = (detail == null || detail.isEmpty) ? null : detail,
        super('The device rejected the request: ${status.name}${(detail == null || detail.isEmpty) ? '' : ' ($detail)'}');

  final Status status;
  final String? detail;
}

/// The link commands of `proto/link.proto` over a secure link, and [send] for
/// the application's own commands. One command runs at a time. Each request
/// has a new id, and the response with that id is awaited for
/// [BlueConnectOptions.commandTimeout].
final class SecurePeripheral {
  SecurePeripheral(this.peripheral, BlueConnectOptions options, LinkSecurity security)
      : _commandTimeout = options.commandTimeout,
        _link = SecureLink(peripheral, maxFrame, security, logPlaintext: options.logPlaintext);

  /// Cap on a reassembled GATT message. The value is arbitrary and specific
  /// to this implementation; it is not negotiated, so it must equal the
  /// firmware's `SEG_MAX_MESSAGE` and the two should be kept in sync.
  static const maxFrame = 2304;
  static const maxEncodedRequest = maxFrame - 1 - LinkProtocol.tagLength;

  /// Longer than the firmware's 30 s registration window (`REGISTRATION_WINDOW_SECONDS`),
  /// an arbitrary implementation value. The two should be kept in sync, so
  /// that the app is still waiting when the device answers at the end of the
  /// window.
  static const registerTimeout = Duration(seconds: 40);

  /// The longest MCUmgr frame the device accepts or returns (`DFU_FRAME_MAX`
  /// in dfu.h).
  static const maxMcuMgrFrame = 2048;

  /// Longer than the 30 s the firmware waits for MCUmgr's reply
  /// (`DFU_REPLY_SECONDS` in dfu.c), so that the app is still waiting when the
  /// device reports that MCUmgr did not reply.
  static const mcuMgrTimeout = Duration(seconds: 40);

  /// How long [close] waits, from the moment it sends `Close`, for the device
  /// to disconnect. The firmware disconnects `CLOSE_DELAY_MS` (gatt_service.c)
  /// after its response.
  static const closeTimeout = Duration(seconds: 1);

  final BlePeripheral peripheral;
  final SecureLink _link;
  final Duration _commandTimeout;
  final _gate = AsyncGate();
  int _nextId = 0;
  bool _closed = false;

  /// The device's proven static key once a session has been established.
  Uint8List? get remoteStaticKey => _link.remoteStaticKey;

  /// Runs the Noise handshake now. Without this call, the first command
  /// after connecting runs it.
  Future<void> establish() {
    if (_closed) {
      throw StateError('The peripheral has been closed.');
    }
    return _gate.withLock(_link.establish);
  }

  /// Sends one application request and returns the device's response.
  /// [request] is an encoded `Request` of the application's .proto file, and
  /// the return value is an encoded `Response` of that file. This class does
  /// not decode either one. It adds the request id in front of the request,
  /// and reads the id, status and detail from the response. Those are fields
  /// 1 to 3, which the application's file reserves along with 100 to 199.
  Future<Uint8List> send(Uint8List request) async => (await _exchange(request, _commandTimeout)).$2;

  /// Arms the device's 30 s registration window for [privilege] and waits for the
  /// button. Returns the device key to pin.
  Future<Uint8List> register(PrivilegeLevel privilege) async {
    await _invoke(Request()..registerClient = (RegisterRequest()..privilege = privilege.proto), Response_Result.ack, timeout: registerTimeout);
    return _link.remoteStaticKey!;
  }

  Future<void> unregister() async {
    await _invoke(Request()..unregisterClient = UnregisterRequest(), Response_Result.ack);
  }

  Future<void> enroll(Uint8List clientPublicKey) async {
    await _invoke(Request()..enroll = (EnrollRequest()..clientPublicKey = clientPublicKey), Response_Result.ack);
  }

  /// Sends one MCUmgr frame (an SMP header and its CBOR body) and returns the
  /// frame MCUmgr on the device replies with. Needs a high privilege session.
  Future<Uint8List> mcuMgr(Uint8List frame) async {
    if (frame.length > maxMcuMgrFrame) {
      throw ArgumentError('An MCUmgr frame is at most $maxMcuMgrFrame bytes.');
    }
    final response = await _invoke(Request()..mcumgr = (McuMgrRequest()..frame = frame), Response_Result.mcumgr, timeout: mcuMgrTimeout);
    return Uint8List.fromList(response.mcumgr.frame);
  }

  /// Ends the session and releases the peripheral. When the peripheral is
  /// connected and the handshake has run, `Close` is the last request of the
  /// session, and the device disconnects after it has answered. The
  /// platform reports that disconnection at once. After its own disconnect
  /// call, Android keeps the radio link up for some seconds, and the device
  /// does not advertise in that time.
  ///
  /// [BlePeripheral.close] then disconnects from this side if the device has
  /// not done so within [closeTimeout] or has refused the request. No `Close`
  /// is sent while a command is in flight.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (peripheral.isConnected && _link.isEstablished && _gate.tryAcquire()) {
      try {
        await _requestClose();
      } finally {
        _gate.release();
      }
    }
    await _link.close();
    await peripheral.close();
  }

  /// Sends `Close` and waits for the device to disconnect. The wait ends early
  /// when the device refuses the request or the request fails. The device can
  /// disconnect before its response has arrived, and the request then fails
  /// or stays unanswered, so the response and the disconnection are awaited
  /// together.
  Future<void> _requestClose() async {
    final id = ++_nextId;
    final body = (Request()
          ..id = id
          ..close = CloseRequest())
        .writeToBuffer();
    // The listener is added before the request is written, so the
    // disconnection is not missed.
    final disconnection = Completer<void>();
    final listening = peripheral.states.listen((state) {
      if (state == ConnectionState.disconnected && !disconnection.isCompleted) disconnection.complete();
    });
    // A request that is still unanswered when the wait ends fails when the
    // link is closed, and that failure is dropped here.
    final failure = _receive(id, body).then<Object?>((_) => null, onError: (Object error) => error);
    try {
      final disconnected = await Future.any([
        disconnection.future.then((_) => true),
        failure.then((error) async {
          if (error == null) {
            await disconnection.future;
            return true;
          }
          if (!peripheral.isConnected) return true;
          IoLog.debug('Close failed ($error).');
          return false;
        }),
      ]).timeout(closeTimeout, onTimeout: () => false);
      if (!disconnected) IoLog.debug('The device did not disconnect after Close. Disconnecting from this side.');
    } finally {
      await listening.cancel();
    }
  }

  Future<Response> _invoke(Request request, Response_Result expected, {Duration? timeout}) async {
    final (response, _) = await _exchange(request.writeToBuffer(), timeout ?? _commandTimeout);
    if (response.whichResult() != expected) {
      throw BleTransportException('The response carried ${response.whichResult().name} where ${expected.name} was expected.');
    }
    return response;
  }

  /// Sends [request] with the next request id in front of it, and returns the
  /// response with that id, decoded as a link response and as received. A
  /// field that `link.proto` does not define is skipped by the decoder, so an
  /// application's result does not stop it.
  Future<(Response, Uint8List)> _exchange(Uint8List request, Duration commandTimeout) {
    if (_closed) {
      throw StateError('The peripheral has been closed.');
    }
    return _gate.withLock(() async {
      final id = ++_nextId;
      final body = (BytesBuilder(copy: false)
            ..add((Request()..id = id).writeToBuffer())
            ..add(request))
          .takeBytes();
      if (body.length > maxEncodedRequest) {
        throw StateError('Encoded request is ${body.length} bytes; the maximum is $maxEncodedRequest (type + AEAD tag must fit under $maxFrame).');
      }
      try {
        return await _receive(id, body).timeout(commandTimeout);
      } on TimeoutException {
        // The session is unusable after a timeout: a late reply would arrive on
        // the next command. Close the link so that nothing else reads it.
        await _link.close();
        throw BleTimeoutException('The command timed out after ${commandTimeout.inSeconds}s.');
      }
    });
  }

  Future<(Response, Uint8List)> _receive(int id, Uint8List body) async {
    await _link.send(body);
    while (true) {
      final raw = await _link.receive();
      Response response;
      try {
        response = Response.fromBuffer(raw);
      } on InvalidProtocolBufferException catch (e) {
        throw BleTransportException('Undecodable frame; the stream is desynchronized.', e);
      }
      if (response.id != id) {
        IoLog.debug('Dropping stale response ${response.id} while awaiting $id.');
        continue;
      }
      if (response.status != Status.STATUS_OK) {
        throw CommandException(response.status, response.detail);
      }
      return (response, raw);
    }
  }
}
