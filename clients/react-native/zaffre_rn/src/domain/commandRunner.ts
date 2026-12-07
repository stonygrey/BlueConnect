// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import {
  LinkIdentity,
  LinkSecurity,
  NoiseEnrollmentPayload,
  NoiseQrPayload,
  Status,
  CommandError,
  SecurePeripheral,
  BlueConnectConstants,
  displayName,
  type Advertisement,
  type BleScanner,
} from '@stonygrey/blueconnect';

import { tierInfo, type RegistrationRepository, type Tier } from '../data/registrationRepository';
import type { SelectedDevice } from '../data/selectedDevice';
import { Observable } from '../state/observable';
import { confirmButton } from './deviceModels';
import type { DeviceSession } from './deviceSession';
import type { SessionOptions } from './sessionOptions';
import { describe, type Toasts } from './toasts';

/**
 * Runs one command at a time against the selected device. A command uses the
 * session the user opened on the device's page when there is one. Otherwise
 * it looks the device up in the scan list, opens its own connection, runs,
 * disconnects, and releases the peripheral.
 */
export class CommandRunner extends Observable {
  private busy = false;
  private readonly results = new Map<Tier, string>();

  constructor(
    private readonly scanner: BleScanner,
    private readonly options: SessionOptions,
    private readonly registrations: RegistrationRepository,
    private readonly selected: SelectedDevice,
    private readonly deviceSession: DeviceSession,
    private readonly toasts: Toasts
  ) {
    super();
  }

  get isBusy(): boolean {
    return this.busy;
  }

  /** The registration card's result line. */
  registerResult(tier: Tier): string {
    return this.results.get(tier) ?? '';
  }

  /** Find the selected device, connect, run `body`, and close the session, which disconnects. */
  private async session<T>(security: LinkSecurity, body: (v: SecurePeripheral) => Promise<T>): Promise<T> {
    const peripheral = this.scanner.createPeripheral(await this.selected.find());
    const secure = new SecurePeripheral(peripheral, this.options.current, security);
    try {
      await peripheral.connect();
      return await body(secure);
    } finally {
      await secure.close();
    }
  }

  /**
   * A command on the open session, or on a session of the app's registration
   * with the selected device in the tier. A failure becomes an error toast, and null is returned.
   */
  async run<T>(tier: Tier, body: (v: SecurePeripheral) => Promise<T>): Promise<T | null> {
    if (this.busy) return null;
    this.setBusy(true);
    try {
      const open = this.deviceSession.peripheral(this.selected.id);
      if (open !== null) {
        // A session has one tier, and the device checks each command
        // against it.
        if (this.deviceSession.tier !== tier) {
          throw new Error(`The open session is ${this.deviceSession.tier} privilege. Disconnect to run a ${tier} privilege command.`);
        }
        return await body(open);
      }
      return await this.session(this.registrations.security(this.selected.id, tier), body);
    } catch (e) {
      console.log(`Command failed against '${this.selected.name ?? ''}': ${describe(e)}`);
      this.toasts.error(describe(e));
      return null;
    } finally {
      this.setBusy(false);
    }
  }

  /**
   * Runs `body` with the runner marked busy, for work that opens its own
   * sessions. A failure becomes an error toast.
   */
  async exclusive(body: () => Promise<void>): Promise<void> {
    if (this.busy) return;
    this.setBusy(true);
    try {
      await body();
    } catch (e) {
      console.log(`Failed against '${this.selected.name ?? ''}': ${describe(e)}`);
      this.toasts.error(describe(e));
    } finally {
      this.setBusy(false);
    }
  }

  /**
   * The ceremony: an XX session that accepts any device key, then `Register`, then
   * the button on the board. On Ack the device key is pinned for the tier and
   * the selection moves to the device id.
   */
  async register(tier: Tier): Promise<void> {
    if (this.busy) return;
    this.setBusy(true);
    const button = confirmButton(tier);
    this.results.set(tier, `Press ${button} on the device to confirm…`);
    this.notify();
    try {
      // Registration needs its own connection, and the device accepts one.
      await this.deviceSession.close();
      const device = await this.selected.find();
      const key = await this.session(this.registrations.registrationSecurity(tier), (v) => {
        // The marker a hardware test watches for to confirm over USB.
        console.log(`ZAFFRE-REGISTER: armed ${tier}`);
        return v.register(tierInfo[tier].privilege);
      });
      const id = await this.registrations.record(tier, key, advertisedName(device));
      this.selected.select(id, device.localName);
      this.results.set(tier, '');
    } catch (e) {
      if (e instanceof CommandError && e.status === Status.UNAUTHENTICATED) {
        this.results.set(
          tier,
          e.detail !== null ? `Registration not confirmed: ${e.detail}` : `Registration not confirmed. Press ${button} on the device and try again.`
        );
      } else {
        this.results.set(tier, '');
        this.toasts.error(describe(e));
      }
    } finally {
      this.setBusy(false);
    }
  }

  /**
   * A scanned credential for the tier's card. An `SGNE1` card enrolls the low
   * tier over the air. An `SGNK1` credential is installed with no traffic.
   * Anything else is refused. The device the credential names becomes the
   * selected device.
   */
  async provision(tier: Tier, text: string): Promise<void> {
    const trimmed = text.trim();
    if (trimmed.length === 0) {
      this.toasts.error('Scan the SGNK1 payload first.');
      return;
    }
    const card = NoiseEnrollmentPayload.parse(trimmed);
    if (card !== null) {
      if (tier !== 'low') {
        this.toasts.warning('An enrollment QR enrolls the low tier. Scan it on the low card.');
        return;
      }
      await this.enroll(card);
      return;
    }
    const credential = NoiseQrPayload.parse(trimmed);
    if (credential === null) {
      this.toasts.error('That is not a BlueConnect Noise credential (SGNK1) or enrollment (SGNE1) payload.');
      return;
    }
    if (credential.tier !== tier) {
      this.toasts.warning(`That QR is the ${credential.tier} Noise credential. Scan it on the ${credential.tier} card.`);
      return;
    }
    try {
      // The key is checked before it is stored.
      LinkIdentity.fromPrivateKey(credential.appPrivateKey);
      const id = await this.registrations.record(tier, credential.devicePublicKey, credential.deviceName, 'provisioned', credential.appPrivateKey);
      this.selected.select(id, displayName(credential.deviceName));
    } catch (e) {
      this.toasts.error(describe(e));
    }
  }

  /**
   * One IK session as the enrollment key, with the device key from the card
   * pinned, carrying `Enroll` with the low identity's public key. The
   * enrollment key is used for this call and never stored.
   */
  private async enroll(card: NoiseEnrollmentPayload): Promise<void> {
    if (this.busy) return;
    this.setBusy(true);
    try {
      await this.deviceSession.close();
      const device = await this.selected.find();
      const enrollmentIdentity = LinkIdentity.fromPrivateKey(card.enrollmentPrivateKey);
      const security = new LinkSecurity(enrollmentIdentity, card.devicePublicKey);
      const lowPublicKey = this.registrations.publicKey('low');
      await this.session(security, (v) => v.enroll(lowPublicKey));
      const id = await this.registrations.record('low', card.devicePublicKey, card.deviceName ?? advertisedName(device), 'enrolled');
      this.selected.select(id, device.localName);
    } catch (e) {
      console.log(`Enrollment failed against '${this.selected.name ?? ''}': ${describe(e)}`);
      this.toasts.error(describe(e));
    } finally {
      this.setBusy(false);
    }
  }

  /**
   * Sends `Unregister` on the pinned session, then deletes the local registration even
   * if the call failed. The board can be cleared by its button or over USB, and
   * a registration the device no longer holds would block the next session. Unregister
   * is complete when the app's record is cleared, because the app then holds no
   * key for the tier. A failed call shows a warning toast, which reports only
   * that the device's slot was not cleared.
   */
  async unregister(tier: Tier): Promise<void> {
    if (this.busy) return;
    const id = this.selected.id;
    if (id === null || this.registrations.registration(id, tier) === null) {
      this.toasts.error('Not registered.');
      return;
    }
    this.setBusy(true);
    try {
      await this.deviceSession.close();
      await this.session(this.registrations.security(id, tier), (v) => v.unregister());
    } catch (e) {
      console.log(`Device-side unregister (${tierInfo[tier].logName}) failed; clearing the local registration anyway: ${describe(e)}`);
      this.toasts.warning('Unregistered. Device not reached.');
    } finally {
      this.setBusy(false);
    }
    await this.registrations.clear(id, tier);
    this.results.set(tier, '');
    this.notify();
  }

  /**
   * Opens the session that commands then use, in the high tier when the app
   * is registered in it and in the low tier otherwise. A failure becomes an error
   * toast.
   */
  async connect(): Promise<void> {
    const registered = this.selected.registered;
    const tier: Tier | null = registered?.high ? 'high' : registered?.low ? 'low' : null;
    if (tier === null) {
      this.toasts.error('Not registered.');
      return;
    }
    await this.exclusive(() => this.deviceSession.open(tier));
  }

  async disconnect(): Promise<void> {
    await this.exclusive(() => this.deviceSession.close());
  }

  private setBusy(value: boolean): void {
    this.busy = value;
    this.notify();
  }
}

/**
 * The name to store for a device: the name it advertised, or null when it
 * advertised none, which leaves the name the app already has.
 */
function advertisedName(device: Advertisement): string | null {
  return device.localName === BlueConnectConstants.anonymousDeviceName ? null : device.localName;
}
