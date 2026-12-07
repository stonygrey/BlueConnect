// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import {
  AdvertisingIdentity,
  BlueConnectConstants,
  IoLog,
  ClientEndorsement,
  LinkIdentity,
  LinkSecurity,
  base64Decode,
  base64Encode,
  utf8Decode,
  utf8Encode,
  type BleScanner,
  type IdentityKey,
  type PrivilegeLevel,
} from '@stonygrey/blueconnect';

import { Observable } from '../state/observable';
import type { CredentialStore } from './credentialStore';

/** The two privilege tiers, each with its own app identity. */
export type Tier = 'low' | 'high';

export const tiers: readonly Tier[] = ['low', 'high'];

export interface TierInfo {
  readonly privilege: PrivilegeLevel;
  readonly title: string;
  readonly logName: string;
}

export const tierInfo: Record<Tier, TierInfo> = {
  low: { privilege: 'low', title: 'Low privilege', logName: 'Low' },
  high: { privilege: 'high', title: 'High privilege', logName: 'High' },
};

/** The source of a pin: the button ceremony, a USB-provisioned QR, or enrollment. */
export type CredentialOrigin = 'registered' | 'provisioned' | 'enrolled';

export const originLabels: Record<CredentialOrigin, string> = { registered: 'Registered', provisioned: 'Provisioned', enrolled: 'Enrolled' };

function parseOrigin(value: unknown): CredentialOrigin | null {
  return value === 'registered' || value === 'provisioned' || value === 'enrolled' ? value : null;
}

/** One tier's registration with a device, as stored. */
export interface TierRegistration {
  readonly origin: CredentialOrigin;
  /**
   * A private key that is this app's identity with this one device. It is
   * set only for a provisioned credential, where the QR carried the key.
   * Null means the app's own identity for the tier.
   */
  readonly identity: Uint8Array | null;
}

/** A registered device, as stored. */
export interface RegisteredDevice {
  /** The scanner's id for the device (`AdvertisingIdentity.deviceId`). */
  readonly id: string;
  /** The device's public key. It is the pin for both tiers. */
  readonly key: Uint8Array;
  /** The name the device advertised when it was registered. */
  readonly name: string | null;
  readonly low: TierRegistration | null;
  readonly high: TierRegistration | null;
}

export function registeredName(device: RegisteredDevice): string {
  return device.name ?? BlueConnectConstants.anonymousDeviceName;
}

/** The JSON form of a registered device: byte strings are base64. */
interface StoredRegistration {
  origin: string;
  identity: string | null;
}

interface StoredDevice {
  id: string;
  key: string;
  name: string | null;
  low: StoredRegistration | null;
  high: StoredRegistration | null;
}

const devicesKey = 'zaffre.registrations';
const selectedKey = 'zaffre.selected';
const certKey = (tier: Tier) => `zaffre.link.cert.${tier}`;

/**
 * The app's registrations. The app can be registered with any number of devices, in
 * either tier or both. Its own identity for a tier is shared by all devices.
 *
 * The registrations are one JSON document in the credential store. After every
 * change the repository gives the scanner the token key of each registration. The
 * keys are not stored.
 *
 * An endorsement of the app's own identity is optional. It is stored under
 * `zaffre.link.cert.<tier>`, and at start it is read from `noise-<tier>.cert`
 * in the app's documents directory, as 97 bytes or as hexadecimal text.
 *
 * The store is asynchronous, so the repository loads after construction and
 * reports `isLoaded`.
 */
export class RegistrationRepository extends Observable {
  private readonly identities = new Map<Tier, LinkIdentity>();
  private readonly endorsements = new Map<Tier, Uint8Array>();
  private all: RegisteredDevice[] = [];
  private loaded = false;

  constructor(
    private readonly store: CredentialStore,
    private readonly scanner: BleScanner,
    /** Reads a file from the app's documents directory, or returns null when there is none. */
    private readonly readDocument: (name: string) => Promise<Uint8Array | null>
  ) {
    super();
  }

  get isLoaded(): boolean {
    return this.loaded;
  }

  get devices(): readonly RegisteredDevice[] {
    return this.all;
  }

  async load(): Promise<void> {
    for (const tier of tiers) {
      const identity = await this.loadOrGenerateIdentity(tier);
      this.identities.set(tier, identity);
      await this.importEndorsementFile(tier);
      const storedCert = await this.store.get(certKey(tier));
      if (storedCert && ClientEndorsement.isBlobFor(storedCert, identity.publicKey)) this.endorsements.set(tier, storedCert);
      const cert = this.endorsements.get(tier);
      console.log(`ZAFFRE-NOISE-PUB: ${tierInfo[tier].logName} ${IoLog.hex(identity.publicKey)} cert=${cert ? `${cert.length}B` : 'none'}.`);
    }
    const stored = text(await this.store.get(devicesKey));
    if (stored !== null) {
      try {
        this.all = (JSON.parse(stored) as StoredDevice[]).map(fromStored);
      } catch (e) {
        console.log(`The stored registrations could not be read and are ignored: ${String(e)}`);
      }
    }
    this.publishIdentityKeys();
    this.loaded = true;
    this.notify();
  }

  /** The id of the last selected registered device, kept between runs. */
  async selectedId(): Promise<string | null> {
    return text(await this.store.get(selectedKey));
  }

  setSelectedId(id: string): Promise<void> {
    return this.store.set(selectedKey, utf8Encode(id));
  }

  device(id: string | null): RegisteredDevice | null {
    return this.all.find((d) => d.id === id) ?? null;
  }

  registration(deviceId: string | null, tier: Tier): TierRegistration | null {
    return this.device(deviceId)?.[tier] ?? null;
  }

  /** The public key of the app's own identity for the tier. */
  publicKey(tier: Tier): Uint8Array {
    return this.identities.get(tier)!.publicKey;
  }

  /**
   * The security for a normal session: IK against the pin when the app is
   * registered with the device in the tier, and XX otherwise.
   */
  security(deviceId: string | null, tier: Tier): LinkSecurity {
    const device = this.device(deviceId);
    const registration = device?.[tier];
    if (!device || !registration) return this.registrationSecurity(tier);
    const identity = registration.identity ? LinkIdentity.fromPrivateKey(registration.identity) : this.identities.get(tier)!;
    // An endorsement names the app's own key, so it is not sent with a
    // provisioned identity.
    return new LinkSecurity(identity, device.key, registration.identity ? null : this.endorsement(tier));
  }

  /** The security for the registration ceremony: XX, any device key accepted. */
  registrationSecurity(tier: Tier): LinkSecurity {
    return new LinkSecurity(this.identities.get(tier)!, null, this.endorsement(tier));
  }

  /** The stored endorsement of the app's own identity for the tier. */
  endorsement(tier: Tier): Uint8Array | null {
    return this.endorsements.get(tier) ?? null;
  }

  /**
   * Stores an endorsement of the app's own identity for the tier. Returns
   * false, and stores nothing, when `blob` is not an endorsement of that
   * identity's public key.
   */
  async installEndorsement(blob: Uint8Array, tier: Tier): Promise<boolean> {
    if (!ClientEndorsement.isBlobFor(blob, this.identities.get(tier)!.publicKey)) return false;
    await this.store.set(certKey(tier), blob);
    this.endorsements.set(tier, blob);
    console.log(`Installed endorsement for ${tierInfo[tier].logName} (${blob.length} B).`);
    return true;
  }

  private async importEndorsementFile(tier: Tier): Promise<void> {
    const name = `noise-${tier}.cert`;
    let blob = await this.readDocument(name);
    if (!blob) return;
    if (blob.length !== ClientEndorsement.blobLength) {
      const text = String.fromCharCode(...blob).trim();
      if (/^([0-9a-fA-F]{2})+$/.test(text)) blob = Uint8Array.from(text.match(/../g)!, (pair) => parseInt(pair, 16));
    }
    if (!(await this.installEndorsement(blob, tier))) {
      console.warn(`Ignoring ${name}: not an endorsement of this identity.`);
    }
  }

  /**
   * Pins the device key for the tier: after the button ceremony (`registered`),
   * after `Enroll` (`enrolled`), or from a QR (`provisioned`, with the QR's
   * private key). A null `deviceName` keeps the name the app has. Resolves to
   * the device id.
   */
  async record(
    tier: Tier,
    deviceKey: Uint8Array,
    deviceName: string | null,
    origin: CredentialOrigin = 'registered',
    identity: Uint8Array | null = null
  ): Promise<string> {
    const id = AdvertisingIdentity.deviceId(deviceKey);
    const existing = this.device(id);
    const updated: RegisteredDevice = {
      id,
      key: deviceKey,
      name: deviceName ?? existing?.name ?? null,
      low: existing?.low ?? null,
      high: existing?.high ?? null,
      [tier]: { origin, identity },
    };
    // A serial number belongs to one device for its whole life, and a
    // factory wipe gives the device a new key and so a new id. A record of
    // another id with this name is the device before a wipe, which no device
    // answers to, so it is removed.
    const serialName = updated.name === BlueConnectConstants.anonymousDeviceName ? null : updated.name;
    await this.save([...this.all.filter((d) => d.id !== id && (serialName === null || d.name !== serialName)), updated]);
    console.log(`${originLabels[origin]} (${tierInfo[tier].logName}) with '${registeredName(updated)}' (${id}).`);
    return id;
  }

  /**
   * Deletes the app's registration with the device in the tier, and the device's
   * record when no tier is left. A provisioned identity is deleted with its
   * registration, and scanning the QR again restores it.
   */
  async clear(deviceId: string, tier: Tier): Promise<void> {
    const device = this.device(deviceId);
    if (device === null) return;
    const updated: RegisteredDevice = { ...device, [tier]: null };
    const others = this.all.filter((d) => d.id !== deviceId);
    await this.save(updated.low || updated.high ? [...others, updated] : others);
  }

  private async save(devices: RegisteredDevice[]): Promise<void> {
    await this.store.set(devicesKey, utf8Encode(JSON.stringify(devices.map(toStored))));
    this.all = devices;
    this.publishIdentityKeys();
    this.notify();
  }

  /** Gives the scanner one token key for each device and tier. */
  private publishIdentityKeys(): void {
    const keys: IdentityKey[] = [];
    for (const device of this.all) {
      for (const tier of tiers) {
        const registration = device[tier];
        if (!registration) continue;
        const key = AdvertisingIdentity.deriveKey(registration.identity ?? this.identities.get(tier)!.privateKey, device.key);
        if (key !== null) keys.push({ deviceId: device.id, slot: tier === 'low' ? 0 : 1, key });
      }
    }
    this.scanner.identityKeys = keys;
  }

  private async loadOrGenerateIdentity(tier: Tier): Promise<LinkIdentity> {
    const key = `zaffre.link.identity.${tier}`;
    const stored = await this.store.get(key);
    if (stored !== null) {
      try {
        return LinkIdentity.fromPrivateKey(stored);
      } catch {
        // A corrupt entry is replaced below.
      }
    }
    const identity = LinkIdentity.generate();
    await this.store.set(key, identity.privateKey);
    console.log(`Generated ${tierInfo[tier].logName} app link identity ${IoLog.hex(identity.publicKey)}.`);
    return identity;
  }
}

function toStored(device: RegisteredDevice): StoredDevice {
  const registration = (p: TierRegistration | null): StoredRegistration | null =>
    p === null ? null : { origin: p.origin, identity: p.identity === null ? null : base64Encode(p.identity) };
  return { id: device.id, key: base64Encode(device.key), name: device.name, low: registration(device.low), high: registration(device.high) };
}

function fromStored(stored: StoredDevice): RegisteredDevice {
  const registration = (p: StoredRegistration | null): TierRegistration | null =>
    p === null ? null : { origin: parseOrigin(p.origin) ?? 'registered', identity: p.identity === null ? null : base64Decode(p.identity) };
  const key = base64Decode(stored.key);
  if (key === null) {
    throw new Error(`The stored key of ${stored.id} is not base64.`);
  }
  return { id: stored.id, key, name: stored.name ?? null, low: registration(stored.low ?? null), high: registration(stored.high ?? null) };
}

function text(bytes: Uint8Array | null): string | null {
  return bytes === null ? null : utf8Decode(bytes);
}
