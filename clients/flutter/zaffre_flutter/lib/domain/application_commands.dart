// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';
import 'package:protobuf/protobuf.dart';

import '../generated/application.pb.dart' as app;

/// The application commands of `proto/application.proto`. Each method encodes
/// an `app.Request`, sends it with [SecurePeripheral.send], and decodes the
/// `app.Response`. `send` throws a [CommandException] when the device answers
/// a command with a status other than OK.
extension ApplicationCommands on SecurePeripheral {
  /// Reads the chip's temperature sensor, in degrees Celsius. Either tier
  /// may run it.
  Future<double> getTemperature() async =>
      (await _invoke(app.Request()..getTemperature = app.GetTemperatureRequest(), app.Response_Result.temperature)).temperature.celsius;

  /// Reads the time between two of the device's advertisements, in
  /// milliseconds. High privilege.
  Future<int> getAdvertisingInterval() async =>
      (await _invoke(app.Request()..getAdvertisingInterval = app.GetAdvertisingIntervalRequest(), app.Response_Result.advertisingInterval))
          .advertisingInterval
          .intervalMs;

  /// Sets the time between two of the device's advertisements, from 20 to
  /// 2000 ms, and returns the interval the device stored. The device uses it
  /// the next time it advertises. High privilege.
  Future<int> setAdvertisingInterval(int milliseconds) async {
    final request = app.Request()..setAdvertisingInterval = (app.SetAdvertisingIntervalRequest()..intervalMs = milliseconds);
    return (await _invoke(request, app.Response_Result.advertisingInterval)).advertisingInterval.intervalMs;
  }

  /// Sends one application request and returns the response, which must
  /// carry [expected].
  Future<app.Response> _invoke(app.Request request, app.Response_Result expected) async {
    final reply = await send(request.writeToBuffer());
    app.Response response;
    try {
      response = app.Response.fromBuffer(reply);
    } on InvalidProtocolBufferException catch (e) {
      throw BleTransportException("The device's response is not an application response.", e);
    }
    if (response.whichResult() != expected) {
      throw BleTransportException('The response carried ${response.whichResult().name} where ${expected.name} was expected.');
    }
    return response;
  }
}
