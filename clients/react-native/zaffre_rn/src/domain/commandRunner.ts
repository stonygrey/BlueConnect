// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import {
  LinkIdentity,
  LinkSecurity,
  NoiseEnrollmentPayload,
  NoiseQrPayload,
  Status,
  VerdigrisError,
  VerdigrisPeripheral,
  BlueConnectConstants,
  displayName,
  type Advertisement,
  type BleScanner,
  type BlueConnectOptions,
} from '@stonygrey/blueconnect';

import { tierInfo, type PairingRepository, type Tier } from '../data/pairingRepository';
import type { SelectedDevice } from '../data/selectedDevice';
import { Observable } from '../state/observable';
import { describe, type Toasts } from './toasts';

/**
 * Runs one Verdigris command at a time against the selected device: each
 * command looks the device up in the scan list, opens its own connection,
 * runs, disconnects, and releases the peripheral.
 */
export class CommandRunner extends Observable {
  private busy = false;
  private readonly led = new Map<Tier, boolean>();
  private readonly results = new Map<Tier, string>();

  constructor(
    private readonly scanner: BleScanner,
    private readonly options: BlueConnectOptions,
    private readonly pairings: PairingRepository,
    private readonly selected: SelectedDevice,
    private readonly toasts: Toasts
  ) {
    super();
  }

  get isBusy(): boolean {
    return this.busy;
  }

  /** LED 1 as last reported by the device, per tier page; null until read. */
  ledOn(tier: Tier): boolean | null {
    return this.led.get(tier) ?? null;
  }

  /** The pairing card's result line. */
  pairResult(tier: Tier): string {
    return this.results.get(tier) ?? '';
  }

  /** Find the selected device, connect, run `body`, disconnect, close. The connection is never kept between commands. */
  private async session<T>(security: LinkSecurity, body: (v: VerdigrisPeripheral) => Promise<T>): Promise<T> {
    const peripheral = this.scanner.createPeripheral(await this.selected.find());
    const verdigris = new VerdigrisPeripheral(peripheral, this.options, security);
    try {
      await peripheral.connect();
      const result = await body(verdigris);
      await peripheral.disconnect();
      return result;
    } finally {
      await verdigris.close();
    }
  }

  /**
   * A command on the session of the app's pairing with the selected device
   * in the tier. A failure becomes an error toast, and null is returned.
   */
  async run<T>(tier: Tier, body: (v: VerdigrisPeripheral) => Promise<T>): Promise<T | null> {
    if (this.busy) return null;
    this.setBusy(true);
    try {
      return await this.session(this.pairings.security(this.selected.id, tier), body);
    } catch (e) {
      console.log(`Verdigris command failed against '${this.selected.name ?? ''}': ${describe(e)}`);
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

  async readLed(tier: Tier): Promise<void> {
    const on = await this.run(tier, (v) => v.getLed());
    if (on !== null) {
      this.led.set(tier, on);
      this.notify();
    }
  }

  /** Tap on the LED: read it when unknown, otherwise switch it. */
  async tapLed(tier: Tier): Promise<void> {
    const current = this.led.get(tier);
    if (current === undefined) {
      await this.readLed(tier);
      return;
    }
    const on = await this.run(tier, (v) => v.setLed(!current));
    if (on !== null) {
      this.led.set(tier, on);
      this.notify();
    }
  }

  /**
   * The ceremony: an XX session that accepts any device key, then `Pair`, then
   * the button on the board. On Ack the device key is pinned for the tier and
   * the selection moves to the device id.
   */
  async pair(tier: Tier): Promise<void> {
    if (this.busy) return;
    this.setBusy(true);
    this.results.set(tier, `Press ${tierInfo[tier].button} on the device to confirm…`);
    this.notify();
    try {
      const device = await this.selected.find();
      const key = await this.session(this.pairings.pairingSecurity(tier), (v) => {
        // The marker a hardware test watches for to confirm over USB.
        console.log(`ZAFFRE-PAIR: armed ${tier}`);
        return v.pair(tierInfo[tier].privilege);
      });
      const id = await this.pairings.record(tier, key, advertisedName(device));
      this.selected.select(id, device.localName);
      this.results.set(tier, '');
    } catch (e) {
      if (e instanceof VerdigrisError && e.status === Status.UNAUTHENTICATED) {
        this.results.set(
          tier,
          e.detail !== null ? `Pairing not confirmed: ${e.detail}` : `Pairing not confirmed. Press ${tierInfo[tier].button} on the device and try again.`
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
      const id = await this.pairings.record(tier, credential.devicePublicKey, credential.deviceName, 'provisioned', credential.appPrivateKey);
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
      const device = await this.selected.find();
      const enrollmentIdentity = LinkIdentity.fromPrivateKey(card.enrollmentPrivateKey);
      const security = new LinkSecurity(enrollmentIdentity, card.devicePublicKey);
      const lowPublicKey = this.pairings.publicKey('low');
      await this.session(security, (v) => v.enroll(lowPublicKey));
      const id = await this.pairings.record('low', card.devicePublicKey, card.deviceName ?? advertisedName(device), 'enrolled');
      this.selected.select(id, device.localName);
    } catch (e) {
      console.log(`Enrollment failed against '${this.selected.name ?? ''}': ${describe(e)}`);
      this.toasts.error(describe(e));
    } finally {
      this.setBusy(false);
    }
  }

  /**
   * Sends `Unpair` on the pinned session, then deletes the local pairing even
   * if the call failed. The board can be cleared by its button or over USB, and
   * a pairing the device no longer holds would block the next session.
   */
  async unpair(tier: Tier): Promise<void> {
    if (this.busy) return;
    const id = this.selected.id;
    if (id === null || this.pairings.pairing(id, tier) === null) {
      this.toasts.error('Not paired.');
      return;
    }
    this.setBusy(true);
    try {
      await this.session(this.pairings.security(id, tier), (v) => v.unpair());
    } catch (e) {
      console.log(`Device-side unpair (${tierInfo[tier].logName}) failed; clearing the local pairing anyway: ${describe(e)}`);
    } finally {
      this.setBusy(false);
    }
    await this.pairings.clear(id, tier);
    this.results.set(tier, '');
    this.notify();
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
