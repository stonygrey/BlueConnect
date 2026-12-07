// This is a generated file - do not edit.
//
// Generated from link.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports
// ignore_for_file: unused_import

import 'dart:convert' as $convert;
import 'dart:core' as $core;
import 'dart:typed_data' as $typed_data;

@$core.Deprecated('Use statusDescriptor instead')
const Status$json = {
  '1': 'Status',
  '2': [
    {'1': 'STATUS_OK', '2': 0},
    {'1': 'STATUS_UNKNOWN_OP', '2': 1},
    {'1': 'STATUS_INVALID_ARGUMENT', '2': 2},
    {'1': 'STATUS_OUT_OF_RANGE', '2': 3},
    {'1': 'STATUS_INTERNAL', '2': 4},
    {'1': 'STATUS_BUSY', '2': 5},
    {'1': 'STATUS_UNAUTHENTICATED', '2': 6},
    {'1': 'STATUS_PERMISSION_DENIED', '2': 7},
  ],
};

/// Descriptor for `Status`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List statusDescriptor = $convert.base64Decode(
    'CgZTdGF0dXMSDQoJU1RBVFVTX09LEAASFQoRU1RBVFVTX1VOS05PV05fT1AQARIbChdTVEFUVV'
    'NfSU5WQUxJRF9BUkdVTUVOVBACEhcKE1NUQVRVU19PVVRfT0ZfUkFOR0UQAxITCg9TVEFUVVNf'
    'SU5URVJOQUwQBBIPCgtTVEFUVVNfQlVTWRAFEhoKFlNUQVRVU19VTkFVVEhFTlRJQ0FURUQQBh'
    'IcChhTVEFUVVNfUEVSTUlTU0lPTl9ERU5JRUQQBw==');

@$core.Deprecated('Use privilegeDescriptor instead')
const Privilege$json = {
  '1': 'Privilege',
  '2': [
    {'1': 'PRIVILEGE_LOW', '2': 0},
    {'1': 'PRIVILEGE_HIGH', '2': 1},
  ],
};

/// Descriptor for `Privilege`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List privilegeDescriptor = $convert.base64Decode(
    'CglQcml2aWxlZ2USEQoNUFJJVklMRUdFX0xPVxAAEhIKDlBSSVZJTEVHRV9ISUdIEAE=');

@$core.Deprecated('Use registerRequestDescriptor instead')
const RegisterRequest$json = {
  '1': 'RegisterRequest',
  '2': [
    {
      '1': 'privilege',
      '3': 1,
      '4': 1,
      '5': 14,
      '6': '.link.Privilege',
      '10': 'privilege'
    },
  ],
};

/// Descriptor for `RegisterRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List registerRequestDescriptor = $convert.base64Decode(
    'Cg9SZWdpc3RlclJlcXVlc3QSLQoJcHJpdmlsZWdlGAEgASgOMg8ubGluay5Qcml2aWxlZ2VSCX'
    'ByaXZpbGVnZQ==');

@$core.Deprecated('Use unregisterRequestDescriptor instead')
const UnregisterRequest$json = {
  '1': 'UnregisterRequest',
};

/// Descriptor for `UnregisterRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List unregisterRequestDescriptor =
    $convert.base64Decode('ChFVbnJlZ2lzdGVyUmVxdWVzdA==');

@$core.Deprecated('Use ackResponseDescriptor instead')
const AckResponse$json = {
  '1': 'AckResponse',
};

/// Descriptor for `AckResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List ackResponseDescriptor =
    $convert.base64Decode('CgtBY2tSZXNwb25zZQ==');

@$core.Deprecated('Use enrollRequestDescriptor instead')
const EnrollRequest$json = {
  '1': 'EnrollRequest',
  '2': [
    {
      '1': 'client_public_key',
      '3': 1,
      '4': 1,
      '5': 12,
      '10': 'clientPublicKey'
    },
  ],
};

/// Descriptor for `EnrollRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List enrollRequestDescriptor = $convert.base64Decode(
    'Cg1FbnJvbGxSZXF1ZXN0EioKEWNsaWVudF9wdWJsaWNfa2V5GAEgASgMUg9jbGllbnRQdWJsaW'
    'NLZXk=');

@$core.Deprecated('Use mcuMgrRequestDescriptor instead')
const McuMgrRequest$json = {
  '1': 'McuMgrRequest',
  '2': [
    {'1': 'frame', '3': 1, '4': 1, '5': 12, '10': 'frame'},
  ],
};

/// Descriptor for `McuMgrRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List mcuMgrRequestDescriptor = $convert
    .base64Decode('Cg1NY3VNZ3JSZXF1ZXN0EhQKBWZyYW1lGAEgASgMUgVmcmFtZQ==');

@$core.Deprecated('Use mcuMgrResponseDescriptor instead')
const McuMgrResponse$json = {
  '1': 'McuMgrResponse',
  '2': [
    {'1': 'frame', '3': 1, '4': 1, '5': 12, '10': 'frame'},
  ],
};

/// Descriptor for `McuMgrResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List mcuMgrResponseDescriptor = $convert
    .base64Decode('Cg5NY3VNZ3JSZXNwb25zZRIUCgVmcmFtZRgBIAEoDFIFZnJhbWU=');

@$core.Deprecated('Use closeRequestDescriptor instead')
const CloseRequest$json = {
  '1': 'CloseRequest',
};

/// Descriptor for `CloseRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List closeRequestDescriptor =
    $convert.base64Decode('CgxDbG9zZVJlcXVlc3Q=');

@$core.Deprecated('Use requestDescriptor instead')
const Request$json = {
  '1': 'Request',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 13, '10': 'id'},
    {
      '1': 'register_client',
      '3': 100,
      '4': 1,
      '5': 11,
      '6': '.link.RegisterRequest',
      '9': 0,
      '10': 'registerClient'
    },
    {
      '1': 'unregister_client',
      '3': 101,
      '4': 1,
      '5': 11,
      '6': '.link.UnregisterRequest',
      '9': 0,
      '10': 'unregisterClient'
    },
    {
      '1': 'enroll',
      '3': 102,
      '4': 1,
      '5': 11,
      '6': '.link.EnrollRequest',
      '9': 0,
      '10': 'enroll'
    },
    {
      '1': 'mcumgr',
      '3': 103,
      '4': 1,
      '5': 11,
      '6': '.link.McuMgrRequest',
      '9': 0,
      '10': 'mcumgr'
    },
    {
      '1': 'close',
      '3': 104,
      '4': 1,
      '5': 11,
      '6': '.link.CloseRequest',
      '9': 0,
      '10': 'close'
    },
  ],
  '8': [
    {'1': 'op'},
  ],
  '9': [
    {'1': 2, '2': 3},
    {'1': 3, '2': 4},
  ],
};

/// Descriptor for `Request`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List requestDescriptor = $convert.base64Decode(
    'CgdSZXF1ZXN0Eg4KAmlkGAEgASgNUgJpZBJACg9yZWdpc3Rlcl9jbGllbnQYZCABKAsyFS5saW'
    '5rLlJlZ2lzdGVyUmVxdWVzdEgAUg5yZWdpc3RlckNsaWVudBJGChF1bnJlZ2lzdGVyX2NsaWVu'
    'dBhlIAEoCzIXLmxpbmsuVW5yZWdpc3RlclJlcXVlc3RIAFIQdW5yZWdpc3RlckNsaWVudBItCg'
    'ZlbnJvbGwYZiABKAsyEy5saW5rLkVucm9sbFJlcXVlc3RIAFIGZW5yb2xsEi0KBm1jdW1nchhn'
    'IAEoCzITLmxpbmsuTWN1TWdyUmVxdWVzdEgAUgZtY3VtZ3ISKgoFY2xvc2UYaCABKAsyEi5saW'
    '5rLkNsb3NlUmVxdWVzdEgAUgVjbG9zZUIECgJvcEoECAIQA0oECAMQBA==');

@$core.Deprecated('Use responseDescriptor instead')
const Response$json = {
  '1': 'Response',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 13, '10': 'id'},
    {
      '1': 'status',
      '3': 2,
      '4': 1,
      '5': 14,
      '6': '.link.Status',
      '10': 'status'
    },
    {'1': 'detail', '3': 3, '4': 1, '5': 9, '10': 'detail'},
    {
      '1': 'ack',
      '3': 100,
      '4': 1,
      '5': 11,
      '6': '.link.AckResponse',
      '9': 0,
      '10': 'ack'
    },
    {
      '1': 'mcumgr',
      '3': 101,
      '4': 1,
      '5': 11,
      '6': '.link.McuMgrResponse',
      '9': 0,
      '10': 'mcumgr'
    },
  ],
  '8': [
    {'1': 'result'},
  ],
};

/// Descriptor for `Response`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List responseDescriptor = $convert.base64Decode(
    'CghSZXNwb25zZRIOCgJpZBgBIAEoDVICaWQSJAoGc3RhdHVzGAIgASgOMgwubGluay5TdGF0dX'
    'NSBnN0YXR1cxIWCgZkZXRhaWwYAyABKAlSBmRldGFpbBIlCgNhY2sYZCABKAsyES5saW5rLkFj'
    'a1Jlc3BvbnNlSABSA2FjaxIuCgZtY3VtZ3IYZSABKAsyFC5saW5rLk1jdU1nclJlc3BvbnNlSA'
    'BSBm1jdW1nckIICgZyZXN1bHQ=');
