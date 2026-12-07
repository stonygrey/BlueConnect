// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

// Written by lib/generate from lib/product.json. Edit lib/product.json and run
// lib/generate instead of editing this file.

/// The values of lib/product.json, which the firmware also has.
abstract final class ProductConstants {
  /// The product's name, which an app shows for a device.
  static const deviceName = 'Verdigris';

  /// The company id that leads the manufacturer data of the advertisement.
  static const manufacturerCompanyId = 0xFFFF;
  static const serviceUuid = '2B200001-465F-4625-94D8-37EC5C99BFB3';
  static const rxCharacteristicUuid = '2B200002-465F-4625-94D8-37EC5C99BFB3';
  static const txCharacteristicUuid = '2B200003-465F-4625-94D8-37EC5C99BFB3';

  /// The name of each model code that the advertisement can carry.
  static const models = <int, String>{
    1: 'nRF52840',
    2: 'nRF54L15',
    3: 'nRF7002',
  };
}
