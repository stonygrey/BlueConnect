// This is a generated file - do not edit.
//
// Generated from link.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

import 'link.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'link.pbenum.dart';

/// Registration, inside a secure session. The device waits for its button and then
/// pins the session's client key into the requested slot. Unregister clears the
/// caller's own slot.
class RegisterRequest extends $pb.GeneratedMessage {
  factory RegisterRequest({
    Privilege? privilege,
  }) {
    final result = RegisterRequest._();
    if (privilege != null) result.privilege = privilege;
    return result;
  }

  RegisterRequest._();

  factory RegisterRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterRequest()..mergeFromBuffer(data, registry);
  factory RegisterRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RegisterRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'link'),
      createEmptyInstance: RegisterRequest.$_createMessage)
    ..aE<Privilege>(1, _omitFieldNames ? '' : 'privilege',
        enumValues: Privilege.values)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterRequest copyWith(void Function(RegisterRequest) updates) =>
      super.copyWith((message) => updates(message as RegisterRequest))
          as RegisterRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RegisterRequest() / RegisterRequest.new instead')
  static RegisterRequest create() => RegisterRequest._();
  static $pb.GeneratedMessage $_createMessage() => RegisterRequest._();
  @$core.override
  RegisterRequest createEmptyInstance() => RegisterRequest._();
  @$core.pragma('dart2js:noInline')
  static RegisterRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RegisterRequest>(
          RegisterRequest.$_createMessage);
  static RegisterRequest? _defaultInstance;

  @$pb.TagNumber(1)
  Privilege get privilege => $_getN(0);
  @$pb.TagNumber(1)
  set privilege(Privilege value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasPrivilege() => $_has(0);
  @$pb.TagNumber(1)
  void clearPrivilege() => $_clearField(1);
}

class UnregisterRequest extends $pb.GeneratedMessage {
  factory UnregisterRequest() => UnregisterRequest._();

  UnregisterRequest._();

  factory UnregisterRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnregisterRequest()..mergeFromBuffer(data, registry);
  factory UnregisterRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnregisterRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnregisterRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'link'),
      createEmptyInstance: UnregisterRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnregisterRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnregisterRequest copyWith(void Function(UnregisterRequest) updates) =>
      super.copyWith((message) => updates(message as UnregisterRequest))
          as UnregisterRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use UnregisterRequest() / UnregisterRequest.new instead')
  static UnregisterRequest create() => UnregisterRequest._();
  static $pb.GeneratedMessage $_createMessage() => UnregisterRequest._();
  @$core.override
  UnregisterRequest createEmptyInstance() => UnregisterRequest._();
  @$core.pragma('dart2js:noInline')
  static UnregisterRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<UnregisterRequest>(
          UnregisterRequest.$_createMessage);
  static UnregisterRequest? _defaultInstance;
}

class AckResponse extends $pb.GeneratedMessage {
  factory AckResponse() => AckResponse._();

  AckResponse._();

  factory AckResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AckResponse()..mergeFromBuffer(data, registry);
  factory AckResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AckResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'AckResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'link'),
      createEmptyInstance: AckResponse.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AckResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AckResponse copyWith(void Function(AckResponse) updates) =>
      super.copyWith((message) => updates(message as AckResponse))
          as AckResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use AckResponse() / AckResponse.new instead')
  static AckResponse create() => AckResponse._();
  static $pb.GeneratedMessage $_createMessage() => AckResponse._();
  @$core.override
  AckResponse createEmptyInstance() => AckResponse._();
  @$core.pragma('dart2js:noInline')
  static AckResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<AckResponse>(
          AckResponse.$_createMessage);
  static AckResponse? _defaultInstance;
}

/// Enrollment, inside a session opened with the device's enrollment key. Pins
/// the given client public key into the low slot, replacing any occupant.
class EnrollRequest extends $pb.GeneratedMessage {
  factory EnrollRequest({
    $core.List<$core.int>? clientPublicKey,
  }) {
    final result = EnrollRequest._();
    if (clientPublicKey != null) result.clientPublicKey = clientPublicKey;
    return result;
  }

  EnrollRequest._();

  factory EnrollRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EnrollRequest()..mergeFromBuffer(data, registry);
  factory EnrollRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EnrollRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'EnrollRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'link'),
      createEmptyInstance: EnrollRequest.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'clientPublicKey', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EnrollRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EnrollRequest copyWith(void Function(EnrollRequest) updates) =>
      super.copyWith((message) => updates(message as EnrollRequest))
          as EnrollRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use EnrollRequest() / EnrollRequest.new instead')
  static EnrollRequest create() => EnrollRequest._();
  static $pb.GeneratedMessage $_createMessage() => EnrollRequest._();
  @$core.override
  EnrollRequest createEmptyInstance() => EnrollRequest._();
  @$core.pragma('dart2js:noInline')
  static EnrollRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<EnrollRequest>(
          EnrollRequest.$_createMessage);
  static EnrollRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get clientPublicKey => $_getN(0);
  @$pb.TagNumber(1)
  set clientPublicKey($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasClientPublicKey() => $_has(0);
  @$pb.TagNumber(1)
  void clearClientPublicKey() => $_clearField(1);
}

/// One MCUmgr frame in each direction: an SMP header and its CBOR body. The
/// device passes the request to Zephyr's MCUmgr and returns MCUmgr's reply.
/// MCUmgr serves the image and OS groups, which is how a firmware update is
/// sent, started, and confirmed. High privilege.
class McuMgrRequest extends $pb.GeneratedMessage {
  factory McuMgrRequest({
    $core.List<$core.int>? frame,
  }) {
    final result = McuMgrRequest._();
    if (frame != null) result.frame = frame;
    return result;
  }

  McuMgrRequest._();

  factory McuMgrRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      McuMgrRequest()..mergeFromBuffer(data, registry);
  factory McuMgrRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      McuMgrRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'McuMgrRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'link'),
      createEmptyInstance: McuMgrRequest.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'frame', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  McuMgrRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  McuMgrRequest copyWith(void Function(McuMgrRequest) updates) =>
      super.copyWith((message) => updates(message as McuMgrRequest))
          as McuMgrRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use McuMgrRequest() / McuMgrRequest.new instead')
  static McuMgrRequest create() => McuMgrRequest._();
  static $pb.GeneratedMessage $_createMessage() => McuMgrRequest._();
  @$core.override
  McuMgrRequest createEmptyInstance() => McuMgrRequest._();
  @$core.pragma('dart2js:noInline')
  static McuMgrRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<McuMgrRequest>(
          McuMgrRequest.$_createMessage);
  static McuMgrRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get frame => $_getN(0);
  @$pb.TagNumber(1)
  set frame($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFrame() => $_has(0);
  @$pb.TagNumber(1)
  void clearFrame() => $_clearField(1);
}

class McuMgrResponse extends $pb.GeneratedMessage {
  factory McuMgrResponse({
    $core.List<$core.int>? frame,
  }) {
    final result = McuMgrResponse._();
    if (frame != null) result.frame = frame;
    return result;
  }

  McuMgrResponse._();

  factory McuMgrResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      McuMgrResponse()..mergeFromBuffer(data, registry);
  factory McuMgrResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      McuMgrResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'McuMgrResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'link'),
      createEmptyInstance: McuMgrResponse.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'frame', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  McuMgrResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  McuMgrResponse copyWith(void Function(McuMgrResponse) updates) =>
      super.copyWith((message) => updates(message as McuMgrResponse))
          as McuMgrResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use McuMgrResponse() / McuMgrResponse.new instead')
  static McuMgrResponse create() => McuMgrResponse._();
  static $pb.GeneratedMessage $_createMessage() => McuMgrResponse._();
  @$core.override
  McuMgrResponse createEmptyInstance() => McuMgrResponse._();
  @$core.pragma('dart2js:noInline')
  static McuMgrResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<McuMgrResponse>(
          McuMgrResponse.$_createMessage);
  static McuMgrResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get frame => $_getN(0);
  @$pb.TagNumber(1)
  set frame($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFrame() => $_has(0);
  @$pb.TagNumber(1)
  void clearFrame() => $_clearField(1);
}

/// Close is the last request of a session. The device sends an AckResponse
/// and then ends the connection itself. Android keeps the radio link up for
/// some seconds after an app disconnects, and the device does not advertise
/// until the link has ended. When the device ends the link, the phone reports
/// the disconnection at once and the device advertises again. Any session may
/// send Close.
class CloseRequest extends $pb.GeneratedMessage {
  factory CloseRequest() => CloseRequest._();

  CloseRequest._();

  factory CloseRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CloseRequest()..mergeFromBuffer(data, registry);
  factory CloseRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CloseRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CloseRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'link'),
      createEmptyInstance: CloseRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CloseRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CloseRequest copyWith(void Function(CloseRequest) updates) =>
      super.copyWith((message) => updates(message as CloseRequest))
          as CloseRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CloseRequest() / CloseRequest.new instead')
  static CloseRequest create() => CloseRequest._();
  static $pb.GeneratedMessage $_createMessage() => CloseRequest._();
  @$core.override
  CloseRequest createEmptyInstance() => CloseRequest._();
  @$core.pragma('dart2js:noInline')
  static CloseRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<CloseRequest>(
          CloseRequest.$_createMessage);
  static CloseRequest? _defaultInstance;
}

enum Request_Op {
  registerClient,
  unregisterClient,
  enroll,
  mcumgr,
  close,
  notSet
}

/// The sender numbers each request, and the response carries the same id. A
/// request with no member of `op` set is an application request.
class Request extends $pb.GeneratedMessage {
  factory Request({
    $core.int? id,
    RegisterRequest? registerClient,
    UnregisterRequest? unregisterClient,
    EnrollRequest? enroll,
    McuMgrRequest? mcumgr,
    CloseRequest? close,
  }) {
    final result = Request._();
    if (id != null) result.id = id;
    if (registerClient != null) result.registerClient = registerClient;
    if (unregisterClient != null) result.unregisterClient = unregisterClient;
    if (enroll != null) result.enroll = enroll;
    if (mcumgr != null) result.mcumgr = mcumgr;
    if (close != null) result.close = close;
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
    100: Request_Op.registerClient,
    101: Request_Op.unregisterClient,
    102: Request_Op.enroll,
    103: Request_Op.mcumgr,
    104: Request_Op.close,
    0: Request_Op.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Request',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'link'),
      createEmptyInstance: Request.$_createMessage)
    ..oo(0, [100, 101, 102, 103, 104])
    ..aI(1, _omitFieldNames ? '' : 'id', fieldType: $pb.PbFieldType.OU3)
    ..aOM<RegisterRequest>(100, _omitFieldNames ? '' : 'registerClient',
        subBuilder: RegisterRequest.$_createMessage)
    ..aOM<UnregisterRequest>(101, _omitFieldNames ? '' : 'unregisterClient',
        subBuilder: UnregisterRequest.$_createMessage)
    ..aOM<EnrollRequest>(102, _omitFieldNames ? '' : 'enroll',
        subBuilder: EnrollRequest.$_createMessage)
    ..aOM<McuMgrRequest>(103, _omitFieldNames ? '' : 'mcumgr',
        subBuilder: McuMgrRequest.$_createMessage)
    ..aOM<CloseRequest>(104, _omitFieldNames ? '' : 'close',
        subBuilder: CloseRequest.$_createMessage)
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

  @$pb.TagNumber(100)
  @$pb.TagNumber(101)
  @$pb.TagNumber(102)
  @$pb.TagNumber(103)
  @$pb.TagNumber(104)
  Request_Op whichOp() => _Request_OpByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(100)
  @$pb.TagNumber(101)
  @$pb.TagNumber(102)
  @$pb.TagNumber(103)
  @$pb.TagNumber(104)
  void clearOp() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  $core.int get id => $_getIZ(0);
  @$pb.TagNumber(1)
  set id($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(100)
  RegisterRequest get registerClient => $_getN(1);
  @$pb.TagNumber(100)
  set registerClient(RegisterRequest value) => $_setField(100, value);
  @$pb.TagNumber(100)
  $core.bool hasRegisterClient() => $_has(1);
  @$pb.TagNumber(100)
  void clearRegisterClient() => $_clearField(100);
  @$pb.TagNumber(100)
  RegisterRequest ensureRegisterClient() => $_ensure(1);

  @$pb.TagNumber(101)
  UnregisterRequest get unregisterClient => $_getN(2);
  @$pb.TagNumber(101)
  set unregisterClient(UnregisterRequest value) => $_setField(101, value);
  @$pb.TagNumber(101)
  $core.bool hasUnregisterClient() => $_has(2);
  @$pb.TagNumber(101)
  void clearUnregisterClient() => $_clearField(101);
  @$pb.TagNumber(101)
  UnregisterRequest ensureUnregisterClient() => $_ensure(2);

  @$pb.TagNumber(102)
  EnrollRequest get enroll => $_getN(3);
  @$pb.TagNumber(102)
  set enroll(EnrollRequest value) => $_setField(102, value);
  @$pb.TagNumber(102)
  $core.bool hasEnroll() => $_has(3);
  @$pb.TagNumber(102)
  void clearEnroll() => $_clearField(102);
  @$pb.TagNumber(102)
  EnrollRequest ensureEnroll() => $_ensure(3);

  @$pb.TagNumber(103)
  McuMgrRequest get mcumgr => $_getN(4);
  @$pb.TagNumber(103)
  set mcumgr(McuMgrRequest value) => $_setField(103, value);
  @$pb.TagNumber(103)
  $core.bool hasMcumgr() => $_has(4);
  @$pb.TagNumber(103)
  void clearMcumgr() => $_clearField(103);
  @$pb.TagNumber(103)
  McuMgrRequest ensureMcumgr() => $_ensure(4);

  @$pb.TagNumber(104)
  CloseRequest get close => $_getN(5);
  @$pb.TagNumber(104)
  set close(CloseRequest value) => $_setField(104, value);
  @$pb.TagNumber(104)
  $core.bool hasClose() => $_has(5);
  @$pb.TagNumber(104)
  void clearClose() => $_clearField(104);
  @$pb.TagNumber(104)
  CloseRequest ensureClose() => $_ensure(5);
}

enum Response_Result { ack, mcumgr, notSet }

/// The device sets id, status, and detail on every response, including the
/// response to an application request. A response with a status other than
/// STATUS_OK has no result.
class Response extends $pb.GeneratedMessage {
  factory Response({
    $core.int? id,
    Status? status,
    $core.String? detail,
    AckResponse? ack,
    McuMgrResponse? mcumgr,
  }) {
    final result = Response._();
    if (id != null) result.id = id;
    if (status != null) result.status = status;
    if (detail != null) result.detail = detail;
    if (ack != null) result.ack = ack;
    if (mcumgr != null) result.mcumgr = mcumgr;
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
    100: Response_Result.ack,
    101: Response_Result.mcumgr,
    0: Response_Result.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Response',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'link'),
      createEmptyInstance: Response.$_createMessage)
    ..oo(0, [100, 101])
    ..aI(1, _omitFieldNames ? '' : 'id', fieldType: $pb.PbFieldType.OU3)
    ..aE<Status>(2, _omitFieldNames ? '' : 'status', enumValues: Status.values)
    ..aOS(3, _omitFieldNames ? '' : 'detail')
    ..aOM<AckResponse>(100, _omitFieldNames ? '' : 'ack',
        subBuilder: AckResponse.$_createMessage)
    ..aOM<McuMgrResponse>(101, _omitFieldNames ? '' : 'mcumgr',
        subBuilder: McuMgrResponse.$_createMessage)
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

  @$pb.TagNumber(100)
  @$pb.TagNumber(101)
  Response_Result whichResult() => _Response_ResultByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(100)
  @$pb.TagNumber(101)
  void clearResult() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  $core.int get id => $_getIZ(0);
  @$pb.TagNumber(1)
  set id($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  Status get status => $_getN(1);
  @$pb.TagNumber(2)
  set status(Status value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasStatus() => $_has(1);
  @$pb.TagNumber(2)
  void clearStatus() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get detail => $_getSZ(2);
  @$pb.TagNumber(3)
  set detail($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDetail() => $_has(2);
  @$pb.TagNumber(3)
  void clearDetail() => $_clearField(3);

  @$pb.TagNumber(100)
  AckResponse get ack => $_getN(3);
  @$pb.TagNumber(100)
  set ack(AckResponse value) => $_setField(100, value);
  @$pb.TagNumber(100)
  $core.bool hasAck() => $_has(3);
  @$pb.TagNumber(100)
  void clearAck() => $_clearField(100);
  @$pb.TagNumber(100)
  AckResponse ensureAck() => $_ensure(3);

  @$pb.TagNumber(101)
  McuMgrResponse get mcumgr => $_getN(4);
  @$pb.TagNumber(101)
  set mcumgr(McuMgrResponse value) => $_setField(101, value);
  @$pb.TagNumber(101)
  $core.bool hasMcumgr() => $_has(4);
  @$pb.TagNumber(101)
  void clearMcumgr() => $_clearField(101);
  @$pb.TagNumber(101)
  McuMgrResponse ensureMcumgr() => $_ensure(4);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
