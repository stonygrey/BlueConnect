// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { SecurePeripheral, type BleScanner } from '@stonygrey/blueconnect';

import type { RegistrationRepository, Tier } from '../data/registrationRepository';
import type { SelectedDevice } from '../data/selectedDevice';
import { Observable } from '../state/observable';
import type { SessionOptions } from './sessionOptions';

/**
 * The session the user opened with Connect on the device's page. The app has
 * at most one. While it is open, commands, MCUmgr, and a firmware update use
 * it. With no session open, each of them opens a connection for itself.
 *
 * The session is closed when the device disconnects, and when another device
 * or none is selected.
 */
export class DeviceSession extends Observable {
  private secure: SecurePeripheral | null = null;
  private unwatch: (() => void) | null = null;
  private openId: string | null = null;
  private openTier: Tier | null = null;

  /**
   * Called when the session ends because the device disconnected, and not
   * when `close` ends it.
   */
  onLost: (() => void) | null = null;

  constructor(
    private readonly scanner: BleScanner,
    private readonly options: SessionOptions,
    private readonly registrations: RegistrationRepository,
    private readonly selected: SelectedDevice
  ) {
    super();
    selected.subscribe(() => {
      if (this.openId !== null && selected.id !== this.openId) void this.close();
    });
  }

  /** The id of the device the session is with; null when none is open. */
  get deviceId(): string | null {
    return this.openId;
  }

  /** The tier of the registration the session was opened with. */
  get tier(): Tier | null {
    return this.openTier;
  }

  /** The open session when it is with the device `id`; null otherwise. */
  peripheral(id: string | null): SecurePeripheral | null {
    return id !== null && id === this.openId ? this.secure : null;
  }

  /**
   * Connects to the selected device and runs the Noise handshake with the
   * app's registration in `tier`, so that a registration the device does not have fails
   * here.
   */
  async open(tier: Tier): Promise<void> {
    await this.close();
    const id = this.selected.id;
    const secure = new SecurePeripheral(this.scanner.createPeripheral(await this.selected.find()), this.options.current, this.registrations.security(id, tier));
    try {
      await secure.peripheral.connect();
      await secure.establish();
    } catch (e) {
      await secure.close();
      throw e;
    }
    this.secure = secure;
    this.openId = id;
    this.openTier = tier;
    this.unwatch = secure.peripheral.onStateChange((state) => {
      if (state === 'disconnected') void this.release(secure, true);
    });
    this.notify();
  }

  async close(): Promise<void> {
    if (this.secure !== null) await this.release(this.secure);
  }

  /**
   * Closes `secure` when it is the open session. A session that was replaced
   * while the call was waiting is left alone.
   */
  private async release(secure: SecurePeripheral, lost = false): Promise<void> {
    if (this.secure !== secure) return;
    this.secure = null;
    this.openId = null;
    this.openTier = null;
    this.unwatch?.();
    this.unwatch = null;
    this.notify();
    if (lost) this.onLost?.();
    await secure.close();
  }
}
