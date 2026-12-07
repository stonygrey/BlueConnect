// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:blueconnect/blueconnect.dart';

/// [ProductConstants.manufacturerCompanyId] as the two bytes at the start of
/// manufacturer data, low byte first.
const companyIdBytes = [ProductConstants.manufacturerCompanyId & 0xFF, ProductConstants.manufacturerCompanyId >> 8];

/// [ProductConstants.serviceUuid] as the 16 bytes of a 128-bit service UUID
/// structure, which are the bytes of the string from last to first.
final serviceUuidBytes = () {
  final digits = ProductConstants.serviceUuid.replaceAll('-', '');
  return [for (var i = digits.length - 2; i >= 0; i -= 2) int.parse(digits.substring(i, i + 2), radix: 16)];
}();
