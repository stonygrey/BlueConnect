// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'credential_store.dart';

/// The link log's switch and capacity, as they were last set.
abstract interface class LinkLogSettings {
  /// The switch; null when none is stored.
  Future<bool?> enabled();

  Future<void> setEnabled(bool enabled);

  /// The capacity in bytes; null when none is stored.
  Future<int?> capacity();

  Future<void> setCapacity(int capacity);
}

/// The settings in the app's [CredentialStore], which is the one store the
/// app has. Each value is stored as text: `true` or `false`, and the capacity
/// as a decimal count of bytes.
final class StoredLinkLogSettings implements LinkLogSettings {
  StoredLinkLogSettings(this._store);

  static const _enabledKey = 'zaffre.linklog.enabled';
  static const _capacityKey = 'zaffre.linklog.capacity';

  final CredentialStore _store;

  @override
  Future<bool?> enabled() async {
    final stored = await _text(_enabledKey);
    return stored == null ? null : bool.parse(stored);
  }

  @override
  Future<void> setEnabled(bool enabled) => _store.set(_enabledKey, Uint8List.fromList(utf8.encode('$enabled')));

  @override
  Future<int?> capacity() async {
    final stored = await _text(_capacityKey);
    return stored == null ? null : int.parse(stored);
  }

  @override
  Future<void> setCapacity(int capacity) => _store.set(_capacityKey, Uint8List.fromList(utf8.encode('$capacity')));

  Future<String?> _text(String key) async {
    final bytes = await _store.get(key);
    return bytes == null ? null : utf8.decode(bytes);
  }
}
