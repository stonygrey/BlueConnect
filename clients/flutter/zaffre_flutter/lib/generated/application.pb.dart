// This is a generated file - do not edit.
//
// Generated from application.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

/// Reads the temperature of the chip's sensor, in degrees Celsius. Either
/// privilege tier may run it. A board with no sensor answers
/// STATUS_UNKNOWN_OP.
class GetTemperatureRequest extends $pb.GeneratedMessage {
  factory GetTemperatureRequest() => GetTemperatureRequest._();

  GetTemperatureRequest._();

  factory GetTemperatureRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetTemperatureRequest()..mergeFromBuffer(data, registry);
  factory GetTemperatureRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetTemperatureRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetTemperatureRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'application'),
      createEmptyInstance: GetTemperatureRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetTemperatureRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetTemperatureRequest copyWith(
          void Function(GetTemperatureRequest) updates) =>
      super.copyWith((message) => updates(message as GetTemperatureRequest))
          as GetTemperatureRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetTemperatureRequest() / GetTemperatureRequest.new instead')
  static GetTemperatureRequest create() => GetTemperatureRequest._();
  static $pb.GeneratedMessage $_createMessage() => GetTemperatureRequest._();
  @$core.override
  GetTemperatureRequest createEmptyInstance() => GetTemperatureRequest._();
  @$core.pragma('dart2js:noInline')
  static GetTemperatureRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetTemperatureRequest>(
          GetTemperatureRequest.$_createMessage);
  static GetTemperatureRequest? _defaultInstance;
}

class TemperatureResponse extends $pb.GeneratedMessage {
  factory TemperatureResponse({
    $core.double? celsius,
  }) {
    final result = TemperatureResponse._();
    if (celsius != null) result.celsius = celsius;
    return result;
  }

  TemperatureResponse._();

  factory TemperatureResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TemperatureResponse()..mergeFromBuffer(data, registry);
  factory TemperatureResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TemperatureResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'TemperatureResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'application'),
      createEmptyInstance: TemperatureResponse.$_createMessage)
    ..aD(1, _omitFieldNames ? '' : 'celsius')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TemperatureResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TemperatureResponse copyWith(void Function(TemperatureResponse) updates) =>
      super.copyWith((message) => updates(message as TemperatureResponse))
          as TemperatureResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use TemperatureResponse() / TemperatureResponse.new instead')
  static TemperatureResponse create() => TemperatureResponse._();
  static $pb.GeneratedMessage $_createMessage() => TemperatureResponse._();
  @$core.override
  TemperatureResponse createEmptyInstance() => TemperatureResponse._();
  @$core.pragma('dart2js:noInline')
  static TemperatureResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<TemperatureResponse>(
          TemperatureResponse.$_createMessage);
  static TemperatureResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.double get celsius => $_getN(0);
  @$pb.TagNumber(1)
  set celsius($core.double value) => $_setDouble(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCelsius() => $_has(0);
  @$pb.TagNumber(1)
  void clearCelsius() => $_clearField(1);
}

/// The time between two of the device's advertisements, in milliseconds. Both
/// commands need the high tier. The device stores the interval and uses it the
/// next time it advertises, which is after the client disconnects. It refuses
/// a value under 20 or over 2000 with STATUS_OUT_OF_RANGE. A new device
/// advertises every 100 ms.
class GetAdvertisingIntervalRequest extends $pb.GeneratedMessage {
  factory GetAdvertisingIntervalRequest() => GetAdvertisingIntervalRequest._();

  GetAdvertisingIntervalRequest._();

  factory GetAdvertisingIntervalRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetAdvertisingIntervalRequest()..mergeFromBuffer(data, registry);
  factory GetAdvertisingIntervalRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetAdvertisingIntervalRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetAdvertisingIntervalRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'application'),
      createEmptyInstance: GetAdvertisingIntervalRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetAdvertisingIntervalRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetAdvertisingIntervalRequest copyWith(
          void Function(GetAdvertisingIntervalRequest) updates) =>
      super.copyWith(
              (message) => updates(message as GetAdvertisingIntervalRequest))
          as GetAdvertisingIntervalRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetAdvertisingIntervalRequest() / GetAdvertisingIntervalRequest.new instead')
  static GetAdvertisingIntervalRequest create() =>
      GetAdvertisingIntervalRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetAdvertisingIntervalRequest._();
  @$core.override
  GetAdvertisingIntervalRequest createEmptyInstance() =>
      GetAdvertisingIntervalRequest._();
  @$core.pragma('dart2js:noInline')
  static GetAdvertisingIntervalRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetAdvertisingIntervalRequest>(
          GetAdvertisingIntervalRequest.$_createMessage);
  static GetAdvertisingIntervalRequest? _defaultInstance;
}

class SetAdvertisingIntervalRequest extends $pb.GeneratedMessage {
  factory SetAdvertisingIntervalRequest({
    $core.int? intervalMs,
  }) {
    final result = SetAdvertisingIntervalRequest._();
    if (intervalMs != null) result.intervalMs = intervalMs;
    return result;
  }

  SetAdvertisingIntervalRequest._();

  factory SetAdvertisingIntervalRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetAdvertisingIntervalRequest()..mergeFromBuffer(data, registry);
  factory SetAdvertisingIntervalRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetAdvertisingIntervalRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetAdvertisingIntervalRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'application'),
      createEmptyInstance: SetAdvertisingIntervalRequest.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'intervalMs', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetAdvertisingIntervalRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetAdvertisingIntervalRequest copyWith(
          void Function(SetAdvertisingIntervalRequest) updates) =>
      super.copyWith(
              (message) => updates(message as SetAdvertisingIntervalRequest))
          as SetAdvertisingIntervalRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SetAdvertisingIntervalRequest() / SetAdvertisingIntervalRequest.new instead')
  static SetAdvertisingIntervalRequest create() =>
      SetAdvertisingIntervalRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      SetAdvertisingIntervalRequest._();
  @$core.override
  SetAdvertisingIntervalRequest createEmptyInstance() =>
      SetAdvertisingIntervalRequest._();
  @$core.pragma('dart2js:noInline')
  static SetAdvertisingIntervalRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetAdvertisingIntervalRequest>(
          SetAdvertisingIntervalRequest.$_createMessage);
  static SetAdvertisingIntervalRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get intervalMs => $_getIZ(0);
  @$pb.TagNumber(1)
  set intervalMs($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasIntervalMs() => $_has(0);
  @$pb.TagNumber(1)
  void clearIntervalMs() => $_clearField(1);
}

class AdvertisingIntervalResponse extends $pb.GeneratedMessage {
  factory AdvertisingIntervalResponse({
    $core.int? intervalMs,
  }) {
    final result = AdvertisingIntervalResponse._();
    if (intervalMs != null) result.intervalMs = intervalMs;
    return result;
  }

  AdvertisingIntervalResponse._();

  factory AdvertisingIntervalResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AdvertisingIntervalResponse()..mergeFromBuffer(data, registry);
  factory AdvertisingIntervalResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AdvertisingIntervalResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'AdvertisingIntervalResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'application'),
      createEmptyInstance: AdvertisingIntervalResponse.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'intervalMs', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AdvertisingIntervalResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AdvertisingIntervalResponse copyWith(
          void Function(AdvertisingIntervalResponse) updates) =>
      super.copyWith(
              (message) => updates(message as AdvertisingIntervalResponse))
          as AdvertisingIntervalResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use AdvertisingIntervalResponse() / AdvertisingIntervalResponse.new instead')
  static AdvertisingIntervalResponse create() =>
      AdvertisingIntervalResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      AdvertisingIntervalResponse._();
  @$core.override
  AdvertisingIntervalResponse createEmptyInstance() =>
      AdvertisingIntervalResponse._();
  @$core.pragma('dart2js:noInline')
  static AdvertisingIntervalResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<AdvertisingIntervalResponse>(
          AdvertisingIntervalResponse.$_createMessage);
  static AdvertisingIntervalResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get intervalMs => $_getIZ(0);
  @$pb.TagNumber(1)
  set intervalMs($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasIntervalMs() => $_has(0);
  @$pb.TagNumber(1)
  void clearIntervalMs() => $_clearField(1);
}

enum Request_Op {
  getTemperature,
  getAdvertisingInterval,
  setAdvertisingInterval,
  notSet
}

class Request extends $pb.GeneratedMessage {
  factory Request({
    GetTemperatureRequest? getTemperature,
    GetAdvertisingIntervalRequest? getAdvertisingInterval,
    SetAdvertisingIntervalRequest? setAdvertisingInterval,
  }) {
    final result = Request._();
    if (getTemperature != null) result.getTemperature = getTemperature;
    if (getAdvertisingInterval != null)
      result.getAdvertisingInterval = getAdvertisingInterval;
    if (setAdvertisingInterval != null)
      result.setAdvertisingInterval = setAdvertisingInterval;
    return result;
  }

  Request._();

  factory Request.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Request()..mergeFromBuffer(data, registry);
  factory Request.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Request()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, Request_Op> _Request_OpByTag = {
    4: Request_Op.getTemperature,
    5: Request_Op.getAdvertisingInterval,
    6: Request_Op.setAdvertisingInterval,
    0: Request_Op.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Request',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'application'),
      createEmptyInstance: Request.$_createMessage)
    ..oo(0, [4, 5, 6])
    ..aOM<GetTemperatureRequest>(4, _omitFieldNames ? '' : 'getTemperature',
        subBuilder: GetTemperatureRequest.$_createMessage)
    ..aOM<GetAdvertisingIntervalRequest>(
        5, _omitFieldNames ? '' : 'getAdvertisingInterval',
        subBuilder: GetAdvertisingIntervalRequest.$_createMessage)
    ..aOM<SetAdvertisingIntervalRequest>(
        6, _omitFieldNames ? '' : 'setAdvertisingInterval',
        subBuilder: SetAdvertisingIntervalRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Request clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Request copyWith(void Function(Request) updates) =>
      super.copyWith((message) => updates(message as Request)) as Request;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Request() / Request.new instead')
  static Request create() => Request._();
  static $pb.GeneratedMessage $_createMessage() => Request._();
  @$core.override
  Request createEmptyInstance() => Request._();
  @$core.pragma('dart2js:noInline')
  static Request getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Request>(Request.$_createMessage);
  static Request? _defaultInstance;

  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  Request_Op whichOp() => _Request_OpByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  void clearOp() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(4)
  GetTemperatureRequest get getTemperature => $_getN(0);
  @$pb.TagNumber(4)
  set getTemperature(GetTemperatureRequest value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasGetTemperature() => $_has(0);
  @$pb.TagNumber(4)
  void clearGetTemperature() => $_clearField(4);
  @$pb.TagNumber(4)
  GetTemperatureRequest ensureGetTemperature() => $_ensure(0);

  @$pb.TagNumber(5)
  GetAdvertisingIntervalRequest get getAdvertisingInterval => $_getN(1);
  @$pb.TagNumber(5)
  set getAdvertisingInterval(GetAdvertisingIntervalRequest value) =>
      $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasGetAdvertisingInterval() => $_has(1);
  @$pb.TagNumber(5)
  void clearGetAdvertisingInterval() => $_clearField(5);
  @$pb.TagNumber(5)
  GetAdvertisingIntervalRequest ensureGetAdvertisingInterval() => $_ensure(1);

  @$pb.TagNumber(6)
  SetAdvertisingIntervalRequest get setAdvertisingInterval => $_getN(2);
  @$pb.TagNumber(6)
  set setAdvertisingInterval(SetAdvertisingIntervalRequest value) =>
      $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasSetAdvertisingInterval() => $_has(2);
  @$pb.TagNumber(6)
  void clearSetAdvertisingInterval() => $_clearField(6);
  @$pb.TagNumber(6)
  SetAdvertisingIntervalRequest ensureSetAdvertisingInterval() => $_ensure(2);
}

enum Response_Result { temperature, advertisingInterval, notSet }

class Response extends $pb.GeneratedMessage {
  factory Response({
    TemperatureResponse? temperature,
    AdvertisingIntervalResponse? advertisingInterval,
  }) {
    final result = Response._();
    if (temperature != null) result.temperature = temperature;
    if (advertisingInterval != null)
      result.advertisingInterval = advertisingInterval;
    return result;
  }

  Response._();

  factory Response.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Response()..mergeFromBuffer(data, registry);
  factory Response.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Response()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, Response_Result> _Response_ResultByTag = {
    4: Response_Result.temperature,
    5: Response_Result.advertisingInterval,
    0: Response_Result.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Response',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'application'),
      createEmptyInstance: Response.$_createMessage)
    ..oo(0, [4, 5])
    ..aOM<TemperatureResponse>(4, _omitFieldNames ? '' : 'temperature',
        subBuilder: TemperatureResponse.$_createMessage)
    ..aOM<AdvertisingIntervalResponse>(
        5, _omitFieldNames ? '' : 'advertisingInterval',
        subBuilder: AdvertisingIntervalResponse.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Response clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Response copyWith(void Function(Response) updates) =>
      super.copyWith((message) => updates(message as Response)) as Response;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Response() / Response.new instead')
  static Response create() => Response._();
  static $pb.GeneratedMessage $_createMessage() => Response._();
  @$core.override
  Response createEmptyInstance() => Response._();
  @$core.pragma('dart2js:noInline')
  static Response getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Response>(Response.$_createMessage);
  static Response? _defaultInstance;

  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  Response_Result whichResult() => _Response_ResultByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  void clearResult() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(4)
  TemperatureResponse get temperature => $_getN(0);
  @$pb.TagNumber(4)
  set temperature(TemperatureResponse value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasTemperature() => $_has(0);
  @$pb.TagNumber(4)
  void clearTemperature() => $_clearField(4);
  @$pb.TagNumber(4)
  TemperatureResponse ensureTemperature() => $_ensure(0);

  @$pb.TagNumber(5)
  AdvertisingIntervalResponse get advertisingInterval => $_getN(1);
  @$pb.TagNumber(5)
  set advertisingInterval(AdvertisingIntervalResponse value) =>
      $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasAdvertisingInterval() => $_has(1);
  @$pb.TagNumber(5)
  void clearAdvertisingInterval() => $_clearField(5);
  @$pb.TagNumber(5)
  AdvertisingIntervalResponse ensureAdvertisingInterval() => $_ensure(1);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
