// This is a generated file - do not edit.
//
// Generated from application.proto.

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

@$core.Deprecated('Use getTemperatureRequestDescriptor instead')
const GetTemperatureRequest$json = {
  '1': 'GetTemperatureRequest',
};

/// Descriptor for `GetTemperatureRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List getTemperatureRequestDescriptor =
    $convert.base64Decode('ChVHZXRUZW1wZXJhdHVyZVJlcXVlc3Q=');

@$core.Deprecated('Use temperatureResponseDescriptor instead')
const TemperatureResponse$json = {
  '1': 'TemperatureResponse',
  '2': [
    {'1': 'celsius', '3': 1, '4': 1, '5': 1, '10': 'celsius'},
  ],
};

/// Descriptor for `TemperatureResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List temperatureResponseDescriptor =
    $convert.base64Decode(
        'ChNUZW1wZXJhdHVyZVJlc3BvbnNlEhgKB2NlbHNpdXMYASABKAFSB2NlbHNpdXM=');

@$core.Deprecated('Use getAdvertisingIntervalRequestDescriptor instead')
const GetAdvertisingIntervalRequest$json = {
  '1': 'GetAdvertisingIntervalRequest',
};

/// Descriptor for `GetAdvertisingIntervalRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List getAdvertisingIntervalRequestDescriptor =
    $convert.base64Decode('Ch1HZXRBZHZlcnRpc2luZ0ludGVydmFsUmVxdWVzdA==');

@$core.Deprecated('Use setAdvertisingIntervalRequestDescriptor instead')
const SetAdvertisingIntervalRequest$json = {
  '1': 'SetAdvertisingIntervalRequest',
  '2': [
    {'1': 'interval_ms', '3': 1, '4': 1, '5': 13, '10': 'intervalMs'},
  ],
};

/// Descriptor for `SetAdvertisingIntervalRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List setAdvertisingIntervalRequestDescriptor =
    $convert.base64Decode(
        'Ch1TZXRBZHZlcnRpc2luZ0ludGVydmFsUmVxdWVzdBIfCgtpbnRlcnZhbF9tcxgBIAEoDVIKaW'
        '50ZXJ2YWxNcw==');

@$core.Deprecated('Use advertisingIntervalResponseDescriptor instead')
const AdvertisingIntervalResponse$json = {
  '1': 'AdvertisingIntervalResponse',
  '2': [
    {'1': 'interval_ms', '3': 1, '4': 1, '5': 13, '10': 'intervalMs'},
  ],
};

/// Descriptor for `AdvertisingIntervalResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List advertisingIntervalResponseDescriptor =
    $convert.base64Decode(
        'ChtBZHZlcnRpc2luZ0ludGVydmFsUmVzcG9uc2USHwoLaW50ZXJ2YWxfbXMYASABKA1SCmludG'
        'VydmFsTXM=');

@$core.Deprecated('Use requestDescriptor instead')
const Request$json = {
  '1': 'Request',
  '2': [
    {
      '1': 'get_temperature',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.application.GetTemperatureRequest',
      '9': 0,
      '10': 'getTemperature'
    },
    {
      '1': 'get_advertising_interval',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.application.GetAdvertisingIntervalRequest',
      '9': 0,
      '10': 'getAdvertisingInterval'
    },
    {
      '1': 'set_advertising_interval',
      '3': 6,
      '4': 1,
      '5': 11,
      '6': '.application.SetAdvertisingIntervalRequest',
      '9': 0,
      '10': 'setAdvertisingInterval'
    },
  ],
  '8': [
    {'1': 'op'},
  ],
  '9': [
    {'1': 1, '2': 4},
    {'1': 100, '2': 200},
  ],
};

/// Descriptor for `Request`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List requestDescriptor = $convert.base64Decode(
    'CgdSZXF1ZXN0Ek0KD2dldF90ZW1wZXJhdHVyZRgEIAEoCzIiLmFwcGxpY2F0aW9uLkdldFRlbX'
    'BlcmF0dXJlUmVxdWVzdEgAUg5nZXRUZW1wZXJhdHVyZRJmChhnZXRfYWR2ZXJ0aXNpbmdfaW50'
    'ZXJ2YWwYBSABKAsyKi5hcHBsaWNhdGlvbi5HZXRBZHZlcnRpc2luZ0ludGVydmFsUmVxdWVzdE'
    'gAUhZnZXRBZHZlcnRpc2luZ0ludGVydmFsEmYKGHNldF9hZHZlcnRpc2luZ19pbnRlcnZhbBgG'
    'IAEoCzIqLmFwcGxpY2F0aW9uLlNldEFkdmVydGlzaW5nSW50ZXJ2YWxSZXF1ZXN0SABSFnNldE'
    'FkdmVydGlzaW5nSW50ZXJ2YWxCBAoCb3BKBAgBEARKBQhkEMgB');

@$core.Deprecated('Use responseDescriptor instead')
const Response$json = {
  '1': 'Response',
  '2': [
    {
      '1': 'temperature',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.application.TemperatureResponse',
      '9': 0,
      '10': 'temperature'
    },
    {
      '1': 'advertising_interval',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.application.AdvertisingIntervalResponse',
      '9': 0,
      '10': 'advertisingInterval'
    },
  ],
  '8': [
    {'1': 'result'},
  ],
  '9': [
    {'1': 1, '2': 4},
    {'1': 100, '2': 200},
  ],
};

/// Descriptor for `Response`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List responseDescriptor = $convert.base64Decode(
    'CghSZXNwb25zZRJECgt0ZW1wZXJhdHVyZRgEIAEoCzIgLmFwcGxpY2F0aW9uLlRlbXBlcmF0dX'
    'JlUmVzcG9uc2VIAFILdGVtcGVyYXR1cmUSXQoUYWR2ZXJ0aXNpbmdfaW50ZXJ2YWwYBSABKAsy'
    'KC5hcHBsaWNhdGlvbi5BZHZlcnRpc2luZ0ludGVydmFsUmVzcG9uc2VIAFITYWR2ZXJ0aXNpbm'
    'dJbnRlcnZhbEIICgZyZXN1bHRKBAgBEARKBQhkEMgB');
