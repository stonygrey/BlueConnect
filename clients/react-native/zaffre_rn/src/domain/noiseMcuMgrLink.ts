// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { CommandError, SecurePeripheral } from '@stonygrey/blueconnect';
import type { McuMgrLink } from '@stonygrey/blueconnect-dfu';

/**
 * The link the firmware update module sends its MCUmgr frames through. Each
 * frame goes to the device in a `McuMgr` command on a high privilege Noise
 * session, and the command's reply is the frame MCUmgr answered with.
 *
 * A frame goes through the session `held` returns when there is one, which is
 * the session the user opened on the device's page. Otherwise the session is
 * opened by `open` when a frame is first sent, and again after the device has
 * reset into new firmware. `open` finds the device in the scan
 * list, so a device that has changed its address is still reached.
 */
export class NoiseMcuMgrLink implements McuMgrLink {
  readonly maxFrameLength = SecurePeripheral.maxMcuMgrFrame;

  private readonly listeners = new Set<() => void>();
  private session: SecurePeripheral | null = null;
  private opening: Promise<SecurePeripheral> | null = null;
  private unwatch: (() => void) | null = null;
  /** The held session whose disconnection is being watched for. */
  private watched: SecurePeripheral | null = null;
  private unwatchHeld: (() => void) | null = null;

  constructor(
    private readonly held: () => SecurePeripheral | null,
    private readonly open: () => Promise<SecurePeripheral>
  ) {}

  onDisconnected(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  async exchange(frame: Uint8Array): Promise<Uint8Array> {
    const held = this.held();
    if (held !== null) {
      this.watchHeld(held);
      return held.mcuMgr(frame);
    }
    const secure = await this.connected();
    try {
      return await secure.mcuMgr(frame);
    } catch (e) {
      // The device's own refusal leaves the session open. Any other failure
      // is the link's, and the next frame opens a new session.
      if (!(e instanceof CommandError)) await this.drop(secure);
      throw e;
    }
  }

  async connect(): Promise<void> {
    const held = this.held();
    if (held !== null) {
      this.watchHeld(held);
    } else {
      await this.connected();
    }
  }

  /**
   * Reports the disconnection of a held session, which the update sequence
   * waits for after it has reset the device. The session is not this link's
   * to close.
   */
  private watchHeld(held: SecurePeripheral): void {
    if (this.watched === held) return;
    this.unwatchHeld?.();
    this.watched = held;
    this.unwatchHeld = held.peripheral.onStateChange((state) => {
      if (state !== 'disconnected') return;
      this.unwatchHeld?.();
      this.unwatchHeld = null;
      this.watched = null;
      for (const listener of Array.from(this.listeners)) listener();
    });
  }

  async release(): Promise<void> {
    this.unwatchHeld?.();
    this.unwatchHeld = null;
    this.watched = null;
    if (this.session !== null) await this.drop(this.session);
  }

  /** The open session, or a new one. */
  private async connected(): Promise<SecurePeripheral> {
    if (this.session !== null) return this.session;
    if (this.opening !== null) return this.opening;
    this.opening = this.open();
    try {
      const secure = await this.opening;
      this.session = secure;
      this.unwatch = secure.peripheral.onStateChange((state) => {
        if (state === 'disconnected') void this.drop(secure);
      });
      return secure;
    } finally {
      this.opening = null;
    }
  }

  /**
   * Closes the session and reports the disconnection, which the update
   * sequence waits for after it has reset the device.
   */
  private async drop(secure: SecurePeripheral): Promise<void> {
    if (this.session !== secure) return;
    this.session = null;
    this.unwatch?.();
    this.unwatch = null;
    await secure.close();
    for (const listener of Array.from(this.listeners)) listener();
  }
}
