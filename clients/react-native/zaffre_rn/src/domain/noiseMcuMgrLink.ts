// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { VerdigrisError, VerdigrisPeripheral } from '@stonygrey/blueconnect';
import type { McuMgrLink } from '@stonygrey/blueconnect-dfu';

/**
 * The link the firmware update module sends its MCUmgr frames through. Each
 * frame goes to the device in a `McuMgr` command on a high privilege Noise
 * session, and the command's reply is the frame MCUmgr answered with.
 *
 * The session is opened by `open` when a frame is first sent, and again after
 * the device has reset into new firmware. `open` finds the device in the scan
 * list, so a device that has changed its address is still reached.
 */
export class NoiseMcuMgrLink implements McuMgrLink {
  readonly maxFrameLength = VerdigrisPeripheral.maxMcuMgrFrame;

  private readonly listeners = new Set<() => void>();
  private session: VerdigrisPeripheral | null = null;
  private opening: Promise<VerdigrisPeripheral> | null = null;
  private unwatch: (() => void) | null = null;

  constructor(private readonly open: () => Promise<VerdigrisPeripheral>) {}

  onDisconnected(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  async exchange(frame: Uint8Array): Promise<Uint8Array> {
    const verdigris = await this.connected();
    try {
      return await verdigris.mcuMgr(frame);
    } catch (e) {
      // The device's own refusal leaves the session open. Any other failure
      // is the link's, and the next frame opens a new session.
      if (!(e instanceof VerdigrisError)) await this.drop(verdigris);
      throw e;
    }
  }

  async connect(): Promise<void> {
    await this.connected();
  }

  async release(): Promise<void> {
    if (this.session !== null) await this.drop(this.session);
  }

  /** The open session, or a new one. */
  private async connected(): Promise<VerdigrisPeripheral> {
    if (this.session !== null) return this.session;
    if (this.opening !== null) return this.opening;
    this.opening = this.open();
    try {
      const verdigris = await this.opening;
      this.session = verdigris;
      this.unwatch = verdigris.peripheral.onStateChange((state) => {
        if (state === 'disconnected') void this.drop(verdigris);
      });
      return verdigris;
    } finally {
      this.opening = null;
    }
  }

  /**
   * Closes the session and reports the disconnection, which the update
   * sequence waits for after it has reset the device.
   */
  private async drop(verdigris: VerdigrisPeripheral): Promise<void> {
    if (this.session !== verdigris) return;
    this.session = null;
    this.unwatch?.();
    this.unwatch = null;
    await verdigris.close();
    for (const listener of Array.from(this.listeners)) listener();
  }
}
