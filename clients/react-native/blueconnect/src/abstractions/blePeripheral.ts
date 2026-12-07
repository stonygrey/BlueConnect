// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { Advertisement } from './advertisement';

export type ConnectionState = 'disconnected' | 'connected';

/**
 * One GATT connection to a BlueConnect device. `read` returns one ATT value
 * (one notification); `write` sends raw bytes, split at `mtu`. Segmentation
 * is above this in `SegmentLink`.
 */
export interface BlePeripheral {
  readonly advertisement: Advertisement;
  readonly isConnected: boolean;
  /** The ATT payload size, already `ATT_MTU - 3`. Zero when not connected. */
  readonly mtu: number;
  /** Connects with the retry policy in `BlueConnectOptions`. */
  connect(): Promise<void>;
  disconnect(): Promise<void>;
  /**
   * The next received ATT value, or null when `timeoutMs` passes first. A
   * timed-out read consumes nothing: the next call still gets the next value.
   */
  read(timeoutMs?: number): Promise<Uint8Array | null>;
  /**
   * Sends the bytes as ATT values of `mtu` bytes, the last one shorter when
   * the bytes do not divide evenly, in order. The promise resolves when the
   * device has acknowledged the last value. The values before it are sent
   * without acknowledgement, so several go in one connection event.
   */
  write(bytes: Uint8Array): Promise<void>;
  /** Connection state changes. Returns the unsubscribe function. */
  onStateChange(listener: (state: ConnectionState) => void): () => void;
  /** Disconnects if connected and releases the platform object. Idempotent. */
  close(): Promise<void>;
}

/**
 * An optional ability of a peripheral, apart from `BlePeripheral`: the platform
 * lets the app request a short connection interval. A caller tests for it with
 * `isThroughputControl`.
 */
export interface ThroughputControl {
  /**
   * Requests the shortest connection interval the platform grants, for a
   * transfer of many messages. The request lasts until the connection closes.
   */
  requestHighThroughput(): Promise<void>;
}

export function isThroughputControl(peripheral: object): peripheral is ThroughputControl {
  return typeof (peripheral as Partial<ThroughputControl>).requestHighThroughput === 'function';
}
