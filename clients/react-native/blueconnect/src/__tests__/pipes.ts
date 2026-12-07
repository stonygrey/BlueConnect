// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { Advertisement } from '../abstractions/advertisement';
import type { BlePeripheral, ConnectionState } from '../abstractions/blePeripheral';
import { BleTransportError } from '../abstractions/errors';
import { ReceiveQueue } from '../core/receiveQueue';

export const pipeAdvertisement: Advertisement = {
  id: 'pipe',
  platformId: 'pipe',
  localName: 'pipe',
  isConnectable: true,
  isSecured: false,
  model: 0,
  identityTokens: new Uint8Array(0),
  rssi: { valueDbm: -50, minDbm: -50, maxDbm: -50 },
  timestamp: Date.now(),
  status: null,
  formatVersion: null,
  packetCount: 1,
  firstSeen: Date.now(),
  addressSince: Date.now(),
  addressesSeen: 1,
  interval: null,
  lowTokenMatches: false,
  highTokenMatches: false,
  details: {},
};

export function payload(length: number): Uint8Array {
  return Uint8Array.from({ length }, (_, i) => i & 0xff);
}

/**
 * Test double: inbound ATT values are queued by the test, outbound writes
 * are recorded and can be scripted to fail.
 */
export class ScriptedPipe implements BlePeripheral {
  private readonly inbound = new ReceiveQueue();
  readonly written: Uint8Array[] = [];
  private failAt: number | null = null;
  mtu = 20;
  readonly advertisement = pipeAdvertisement;
  readonly isConnected = true;

  enqueue(bytes: number[]): void {
    this.inbound.push(Uint8Array.from(bytes));
  }

  failOnWrite(index: number): void {
    this.failAt = index;
  }

  async connect(): Promise<void> {}

  async disconnect(): Promise<void> {}

  read(timeoutMs?: number): Promise<Uint8Array | null> {
    return this.inbound.pop(timeoutMs);
  }

  async write(bytes: Uint8Array): Promise<void> {
    for (const value of attValues(bytes, this.mtu)) {
      if (this.failAt === this.written.length) {
        this.failAt = null;
        throw new BleTransportError('scripted write failure');
      }
      this.written.push(value);
    }
  }

  onStateChange(_listener: (state: ConnectionState) => void): () => void {
    return () => {};
  }

  async close(): Promise<void> {
    this.inbound.close(new BleTransportError('closed'));
  }
}

/**
 * Two cross-wired in-memory peripherals. Each `write` is one ATT value.
 * `dropped` disconnects a pipe as a device does when it ends the connection.
 * `droppedDuringRead` does the same and fails the read in progress before any
 * state is reported.
 */
export class LoopbackPipe implements BlePeripheral {
  private readonly inbound = new ReceiveQueue();
  private readonly listeners = new Set<(state: ConnectionState) => void>();
  private peer!: LoopbackPipe;
  private connected = true;
  readonly advertisement = pipeAdvertisement;

  /** Whether the pipe was connected when `close` was called; null before the call. */
  connectedAtClose: boolean | null = null;

  private constructor(public mtu: number) {}

  get isConnected(): boolean {
    return this.connected;
  }

  dropped(): void {
    this.connected = false;
    for (const listener of Array.from(this.listeners)) listener('disconnected');
  }

  droppedDuringRead(): void {
    this.connected = false;
    this.inbound.close(new BleTransportError('disconnected'));
  }

  static pair(mtu = 20): [LoopbackPipe, LoopbackPipe] {
    const a = new LoopbackPipe(mtu);
    const b = new LoopbackPipe(mtu);
    a.peer = b;
    b.peer = a;
    return [a, b];
  }

  async connect(): Promise<void> {}

  async disconnect(): Promise<void> {}

  read(timeoutMs?: number): Promise<Uint8Array | null> {
    return this.inbound.pop(timeoutMs);
  }

  async write(bytes: Uint8Array): Promise<void> {
    for (const value of attValues(bytes, this.mtu)) this.peer.inbound.push(value);
  }

  onStateChange(listener: (state: ConnectionState) => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  async close(): Promise<void> {
    this.connectedAtClose ??= this.connected;
    this.connected = false;
    this.inbound.close(new BleTransportError('closed'));
  }
}

/** The ATT values a peripheral sends the bytes of one write as: each `mtu` bytes long, and the last one shorter. */
export function attValues(bytes: Uint8Array, mtu: number): Uint8Array[] {
  const size = Math.max(1, mtu);
  const values: Uint8Array[] = [];
  for (let offset = 0; offset < bytes.length; offset += size) {
    values.push(bytes.slice(offset, Math.min(offset + size, bytes.length)));
  }
  return values;
}
