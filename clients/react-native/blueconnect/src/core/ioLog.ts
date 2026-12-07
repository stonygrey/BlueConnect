// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { SegmentHeader } from './segmentHeader';

const digits = '0123456789ABCDEF';

/** One `_BLE_IO` line, from the prefix to the end of the hex, and the time at which it was logged. */
export interface IoLine {
  readonly time: Date;
  readonly text: string;
}

const listeners = new Set<(line: IoLine) => void>();

/**
 * The device I/O log lines, in the exact format `zaffre trace` parses. Lines go
 * through `sink`, which defaults to `console.log` so that the Metro terminal
 * and the device log carry them; the app may replace it.
 *
 * A listener added with `subscribe` is called with each `_BLE_IO` line whole,
 * with its time, and with none of the other lines that go to `sink`.
 */
export const IoLog = {
  prefix: '_BLE_IO',

  sink: (line: string): void => {
    console.log(line);
  },

  /**
   * Calls `listener` with every `_BLE_IO` line that any link logs from now
   * on, in the order in which the lines are logged, on the call that logs
   * the line. The function returned removes the listener.
   */
  subscribe(listener: (line: IoLine) => void): () => void {
    listeners.add(listener);
    return () => {
      listeners.delete(listener);
    };
  },

  /** Writes one `_BLE_IO` line to `sink` and passes it to each listener. */
  io(line: string): void {
    IoLog.sink(line);
    if (listeners.size === 0) return;
    const logged: IoLine = { time: new Date(), text: line };
    for (const listener of Array.from(listeners)) {
      listener(logged);
    }
  },

  info(line: string): void {
    IoLog.sink(line);
  },

  warn(line: string): void {
    IoLog.sink(line);
  },

  debug(line: string): void {
    IoLog.sink(line);
  },

  message(direction: string, type: number, bytes: Uint8Array): string {
    return `${IoLog.prefix} message ${direction} type=${(type & 0xff).toString(16).padStart(2, '0')} len=${bytes.length} hex=${IoLog.hex(bytes)}`;
  },

  segment(direction: string, seq: number, flags: number, bytes: Uint8Array): string {
    return `${IoLog.prefix} segment ${direction} seq=${seq} flags=${IoLog.formatFlags(flags)} len=${bytes.length} hex=${IoLog.hex(bytes)}`;
  },

  /**
   * A request or a response as it is before sealing or after opening: the
   * encoded `Request` or `Response` of `link.proto`, with any fields of the
   * application behind it. `SecureLink` logs this line only when
   * `BlueConnectOptions.logPlaintext` is set.
   */
  plain(direction: string, bytes: Uint8Array): string {
    return `${IoLog.prefix} plain ${direction} len=${bytes.length} hex=${IoLog.hex(bytes)}`;
  },

  formatFlags(flags: number): string {
    const parts: string[] = [];
    if (flags & SegmentHeader.start) parts.push('start');
    if (flags & SegmentHeader.end) parts.push('end');
    if (flags & SegmentHeader.abort) parts.push('abort');
    return parts.length === 0 ? 'none' : parts.join('+');
  },

  /** Uppercase hex with no separators, as `Convert.ToHexString` produces. */
  hex(bytes: Uint8Array): string {
    let out = '';
    for (const b of bytes) {
      out += digits[(b >> 4) & 0x0f] + digits[b & 0x0f];
    }
    return out;
  },
};
