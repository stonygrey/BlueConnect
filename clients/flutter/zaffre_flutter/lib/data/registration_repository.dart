// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'package:blueconnect/blueconnect.dart';
import 'package:flutter/foundation.dart';

import 'credential_store.dart';

/// The two privilege tiers, each with its own app identity.
enum Tier {
  low(PrivilegeLevel.low, 'Low privilege', 'Low'),
  high(PrivilegeLevel.high, 'High privilege', 'High');

  const Tier(this.privilege, this.title, this.logName);

  final PrivilegeLevel privilege;
  final String title;
  final String logName;

  String get key => name;
}

/// The source of a pin: the button ceremony, a USB-provisioned QR, or
/// enrollment.
enum CredentialOrigin {
  registered('Registered'),
  provisioned('Provisioned'),
  enrolled('Enrolled');

  const CredentialOrigin(this.label);

  final String label;

  static CredentialOrigin? parse(String? value) {
    for (final origin in values) {
      if (origin.name == value) return origin;
    }
    return null;
  }
}

/// One tier's registration with a device, as stored.
final class TierRegistration {
  const TierRegistration(this.origin, [this.identity]);

  final CredentialOrigin origin;

  /// A private key that is this app's identity with this one device. It is
  /// set only for a provisioned credential, where the QR carried the key.
  /// Null means the app's own identity for the tier.
  final Uint8List? identity;

  Map<String, Object?> toJson() => {'origin': origin.name, 'identity': identity == null ? null : base64Encode(identity!)};

  static TierRegistration? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final identity = json['identity'];
    return TierRegistration(
      CredentialOrigin.parse(json['origin'] as String?) ?? CredentialOrigin.registered,
      identity is String ? base64Decode(identity) : null,
    );
  }
}

/// A registered device, as stored.
final class RegisteredDevice {
  const RegisteredDevice({required this.id, required this.key, this.name, this.low, this.high});

  /// The scanner's id for the device (`AdvertisingIdentity.deviceId`).
  final String id;

  /// The device's public key. It is the pin for both tiers.
  final Uint8List key;

  /// The name the device advertised when it was registered.
  final String? name;
  final TierRegistration? low;
  final TierRegistration? high;

  String get displayName => name ?? BlueConnectConstants.anonymousDeviceName;

  TierRegistration? registration(Tier tier) => tier == Tier.low ? low : high;

  RegisteredDevice withRegistration(Tier tier, TierRegistration? registration) => RegisteredDevice(
        id: id,
        key: key,
        name: name,
        low: tier == Tier.low ? registration : low,
        high: tier == Tier.high ? registration : high,
      );

  Map<String, Object?> toJson() =>
      {'id': id, 'key': base64Encode(key), 'name': name, 'low': low?.toJson(), 'high': high?.toJson()};

  static RegisteredDevice fromJson(Map<String, Object?> json) => RegisteredDevice(
        id: json['id'] as String,
        key: base64Decode(json['key'] as String),
        name: json['name'] as String?,
        low: TierRegistration.fromJson(json['low']),
        high: TierRegistration.fromJson(json['high']),
      );
}

/// The app's registrations. The app can be registered with any number of devices, in
/// either tier or both. Its own identity for a tier is shared by all devices.
///
/// The registrations are one JSON document in the credential store. After every
/// change the repository gives the scanner the token key of each registration. The
/// keys are not stored.
///
/// An endorsement of the app's own identity is optional. It is stored under
/// `zaffre.link.cert.<tier>`, and at start it is read from `noise-<tier>.cert`
/// in the app's support directory, as 97 bytes or as hexadecimal text.
///
/// Torann is asynchronous on Flutter, so the repository loads after
/// construction and reports [isLoaded].
final class RegistrationRepository extends ChangeNotifier {
  RegistrationRepository(this._store, this._scanner, this._endorsementDirectory);

  static const _devicesKey = 'zaffre.registrations';
  static const _selectedKey = 'zaffre.selected';

  final CredentialStore _store;
  final BleScanner _scanner;
  final Map<Tier, LinkIdentity> _identities = {};
  final Map<Tier, Uint8List> _endorsements = {};
  final Future<Directory> Function() _endorsementDirectory;
  List<RegisteredDevice> _devices = const [];
  bool _loaded = false;

  bool get isLoaded => _loaded;

  List<RegisteredDevice> get devices => List.unmodifiable(_devices);

  Future<void> load() async {
    for (final tier in Tier.values) {
      final identity = await _loadOrGenerateIdentity(tier);
      _identities[tier] = identity;
      await _importEndorsementFile(tier);
      final stored = await _store.get(_certKey(tier));
      if (stored != null && ClientEndorsement.isBlobFor(stored, identity.publicKey)) _endorsements[tier] = stored;
      final cert = _endorsements[tier];
      debugPrint('ZAFFRE-NOISE-PUB: ${tier.logName} ${IoLog.hex(identity.publicKey)} cert=${cert == null ? 'none' : '${cert.length}B'}.');
    }
    final stored = _text(await _store.get(_devicesKey));
    if (stored != null) {
      try {
        _devices = [for (final entry in jsonDecode(stored) as List) RegisteredDevice.fromJson(entry as Map<String, Object?>)];
      } catch (e) {
        debugPrint('The stored registrations could not be read and are ignored: $e');
      }
    }
    await _publishIdentityKeys();
    _loaded = true;
    notifyListeners();
  }

  /// The id of the last selected registered device, kept between runs.
  Future<String?> selectedId() async => _text(await _store.get(_selectedKey));

  Future<void> setSelectedId(String id) => _store.set(_selectedKey, Uint8List.fromList(utf8.encode(id)));

  RegisteredDevice? device(String? id) {
    for (final device in _devices) {
      if (device.id == id) return device;
    }
    return null;
  }

  TierRegistration? registration(String? deviceId, Tier tier) => device(deviceId)?.registration(tier);

  /// The public key of the app's own identity for the tier.
  Uint8List publicKey(Tier tier) => _identities[tier]!.publicKey;

  /// The security for a normal session: IK against the pin when the app is
  /// registered with the device in the tier, and XX otherwise.
  Future<LinkSecurity> security(String? deviceId, Tier tier) async {
    final device = this.device(deviceId);
    final registration = device?.registration(tier);
    if (device == null || registration == null) return registrationSecurity(tier);
    final provisioned = registration.identity;
    final identity = provisioned == null ? _identities[tier]! : await LinkIdentity.fromPrivateKey(provisioned);
    // An endorsement names the app's own key, so it is not sent with a
    // provisioned identity.
    return LinkSecurity(identity, device.key, provisioned == null ? _endorsements[tier] : null);
  }

  /// The security for the registration ceremony: XX, any device key accepted.
  LinkSecurity registrationSecurity(Tier tier) => LinkSecurity(_identities[tier]!, null, _endorsements[tier]);

  /// The stored endorsement of the app's own identity for the tier.
  Uint8List? endorsement(Tier tier) => _endorsements[tier];

  /// Stores an endorsement of the app's own identity for the tier. Returns
  /// false, and stores nothing, when [blob] is not an endorsement of that
  /// identity's public key.
  Future<bool> installEndorsement(Uint8List blob, Tier tier) async {
    if (!ClientEndorsement.isBlobFor(blob, _identities[tier]!.publicKey)) return false;
    await _store.set(_certKey(tier), blob);
    _endorsements[tier] = blob;
    debugPrint('Installed endorsement for ${tier.logName} (${blob.length} B).');
    return true;
  }

  static String _certKey(Tier tier) => 'zaffre.link.cert.${tier.key}';

  Future<void> _importEndorsementFile(Tier tier) async {
    final file = File('${(await _endorsementDirectory()).path}/noise-${tier.key}.cert');
    if (!await file.exists()) return;
    var blob = await file.readAsBytes();
    if (blob.length != ClientEndorsement.blobLength) {
      final text = String.fromCharCodes(blob).trim();
      final bytes = [for (var i = 0; i + 1 < text.length; i += 2) int.tryParse(text.substring(i, i + 2), radix: 16)];
      if (text.length.isEven && !bytes.contains(null)) blob = Uint8List.fromList(bytes.cast<int>());
    }
    if (!await installEndorsement(blob, tier)) {
      debugPrint('Ignoring ${file.path}: not an endorsement of this identity.');
    }
  }

  /// Pins the device key for the tier: after the button ceremony (`registered`),
  /// after `Enroll` (`enrolled`), or from a QR (`provisioned`, with the QR's
  /// private key). A null [deviceName] keeps the name the app has. Completes
  /// with the device id.
  Future<String> record(
    Tier tier,
    Uint8List deviceKey,
    String? deviceName, {
    CredentialOrigin origin = CredentialOrigin.registered,
    Uint8List? identity,
  }) async {
    final id = AdvertisingIdentity.deviceId(deviceKey);
    final existing = device(id);
    final updated = RegisteredDevice(id: id, key: deviceKey, name: deviceName ?? existing?.name, low: existing?.low, high: existing?.high)
        .withRegistration(tier, TierRegistration(origin, identity));
    // A serial number belongs to one device for its whole life, and a
    // factory wipe gives the device a new key and so a new id. A record of
    // another id with this name is the device before a wipe, which no device
    // answers to, so it is removed.
    final serialName = updated.name == BlueConnectConstants.anonymousDeviceName ? null : updated.name;
    await _save([..._devices.where((d) => d.id != id && (serialName == null || d.name != serialName)), updated]);
    debugPrint("${origin.label} (${tier.logName}) with '${updated.displayName}' ($id).");
    return id;
  }

  /// Deletes the app's registration with the device in the tier, and the device's
  /// record when no tier is left. A provisioned identity is deleted with its
  /// registration, and scanning the QR again restores it.
  Future<void> clear(String deviceId, Tier tier) async {
    final updated = device(deviceId)?.withRegistration(tier, null);
    if (updated == null) return;
    await _save([
      ..._devices.where((d) => d.id != deviceId),
      if (updated.low != null || updated.high != null) updated,
    ]);
  }

  Future<void> _save(List<RegisteredDevice> devices) async {
    await _store.set(_devicesKey, Uint8List.fromList(utf8.encode(jsonEncode([for (final d in devices) d.toJson()]))));
    _devices = devices;
    await _publishIdentityKeys();
    notifyListeners();
  }

  /// Gives the scanner one token key for each device and tier.
  Future<void> _publishIdentityKeys() async {
    final keys = <IdentityKey>[];
    for (final device in _devices) {
      for (final tier in Tier.values) {
        final registration = device.registration(tier);
        if (registration == null) continue;
        final key = await AdvertisingIdentity.deriveKey(registration.identity ?? _identities[tier]!.privateKey, device.key);
        if (key != null) keys.add(IdentityKey(device.id, tier == Tier.low ? 0 : 1, key));
      }
    }
    _scanner.identityKeys = keys;
  }

  Future<LinkIdentity> _loadOrGenerateIdentity(Tier tier) async {
    final key = 'zaffre.link.identity.${tier.key}';
    final stored = await _store.get(key);
    if (stored != null) {
      try {
        return await LinkIdentity.fromPrivateKey(stored);
      } catch (_) {
        // A corrupt entry is replaced below.
      }
    }
    final identity = await LinkIdentity.generate();
    await _store.set(key, identity.privateKey);
    debugPrint('Generated ${tier.logName} app link identity ${IoLog.hex(identity.publicKey)}.');
    return identity;
  }

  static String? _text(Uint8List? bytes) => bytes == null ? null : utf8.decode(bytes);
}
