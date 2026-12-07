// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { utf8Encode, type IoLine } from '@stonygrey/blueconnect';

import type { LinkLogSettings } from '../data/linkLogSettings';
import { Observable } from '../state/observable';
import type { SessionOptions } from './sessionOptions';

function padded(value: number, width: number): string {
  return String(value).padStart(width, '0');
}

/** `value` with a comma between each group of three digits. */
function grouped(value: number): string {
  return String(value).replace(/\B(?=(\d{3})+$)/g, ',');
}

/**
 * The link log: the most recent `_BLE_IO` lines of the source it is given,
 * kept in memory while the switch is on. The lines are those of every
 * session, with any device. Each line is kept as the text of one line of a
 * log file: the time, a space, the line, and a line feed. `zaffre trace`
 * reads a file of such lines.
 *
 * The capacity is a byte count of that text, so the text that `export`
 * returns is never longer than the capacity. A line that would take the total
 * over the capacity is added after the oldest lines are dropped, whole, until
 * it fits.
 *
 * It writes no file, and what it holds is gone when the app ends. The switch
 * and the capacity are stored in `LinkLogSettings` when they change, and
 * `load` reads them. With nothing stored, the switch is on and the capacity
 * is `defaultCapacity`.
 */
export class LinkCapture extends Observable {
  static readonly megabyte = 1024 * 1024;
  static readonly defaultCapacity = 8 * LinkCapture.megabyte;
  /** The capacities the card offers, in bytes. */
  static readonly capacities: readonly number[] = [2, 4, 8, 16, 32].map((megabytes) => megabytes * LinkCapture.megabyte);
  /**
   * The longest time between a line arriving and the notification that
   * reports it. Each notification renders the card, and a firmware update
   * logs a line for every segment, so the lines that arrive within this time
   * are reported by one notification.
   */
  static readonly refreshMs = 100;

  /** One array for each line. The oldest line held is at index `first`. */
  private lines: Uint8Array[] = [];
  private first = 0;
  /** Removes the listener from the source; null while the switch is off. */
  private unsubscribe: (() => void) | null = null;
  private enabled = false;
  private limit = LinkCapture.defaultCapacity;
  private held = 0;
  private refresh: ReturnType<typeof setTimeout> | null = null;

  /**
   * `source` is `IoLog.subscribe`. `setEnabled` sets `logPlaintext` in
   * `options.current` to the switch, which is how the flag reaches the next
   * session. A session that is open keeps the setting it was created with.
   *
   * The capture is on from here, so an app that creates it before it opens a
   * session has the plaintext of its first session.
   */
  constructor(
    private readonly source: (listener: (line: IoLine) => void) => () => void,
    private readonly options: SessionOptions,
    private readonly settings: LinkLogSettings
  ) {
    super();
    this.apply(true);
  }

  get isEnabled(): boolean {
    return this.enabled;
  }

  /** The most text the log keeps, in bytes. */
  get capacity(): number {
    return this.limit;
  }

  /** The length of the text the log holds, in bytes. */
  get used(): number {
    return this.held;
  }

  get lineCount(): number {
    return this.lines.length - this.first;
  }

  /** Applies the stored switch and capacity. A stored capacity that is not one of `capacities` is not applied. */
  async load(): Promise<void> {
    const enabled = await this.settings.enabled();
    const capacity = await this.settings.capacity();
    if (capacity !== null && LinkCapture.capacities.includes(capacity)) {
      this.limit = capacity;
      this.dropUntil(capacity);
    }
    if (enabled !== null && enabled !== this.enabled) this.apply(enabled);
    this.notify();
  }

  /** Turns the switch on or off. Turning it off keeps the lines the log holds, and adds no more. */
  async setEnabled(enabled: boolean): Promise<void> {
    if (enabled === this.enabled) return;
    this.apply(enabled);
    this.notify();
    await this.settings.setEnabled(enabled);
  }

  /** Sets the capacity to one of `capacities`. A smaller capacity drops the oldest lines until the rest fit. */
  async setCapacity(capacity: number): Promise<void> {
    if (!LinkCapture.capacities.includes(capacity)) {
      throw new RangeError('The capacity is 2, 4, 8, 16 or 32 MB.');
    }
    this.limit = capacity;
    this.dropUntil(capacity);
    this.notify();
    await this.settings.setCapacity(capacity);
  }

  clear(): void {
    this.lines = [];
    this.first = 0;
    this.held = 0;
    this.notify();
  }

  /** The text of the lines the log holds, oldest first. It is empty when the log holds none. */
  export(): Uint8Array {
    const text = new Uint8Array(this.held);
    let at = 0;
    for (let index = this.first; index < this.lines.length; index++) {
      text.set(this.lines[index], at);
      at += this.lines[index].length;
    }
    return text;
  }

  /**
   * The usage line of the card, e.g. "1.2 MB of 8 MB used, 7,412 lines". The
   * amount held is in kilobytes below 1 MB, and in megabytes with one decimal
   * place from there.
   */
  get usageText(): string {
    const held = this.held < LinkCapture.megabyte ? `${grouped(Math.round(this.held / 1024))} KB` : `${(this.held / LinkCapture.megabyte).toFixed(1)} MB`;
    const count = this.lineCount;
    return `${held} of ${LinkCapture.capacityText(this.limit)} used, ${grouped(count)} ${count === 1 ? 'line' : 'lines'}`;
  }

  /** A capacity as the card shows it, e.g. "8 MB". */
  static capacityText(capacity: number): string {
    return `${capacity / LinkCapture.megabyte} MB`;
  }

  /**
   * The time in front of an exported line, e.g.
   * `2026-11-30T17:02:11.1080000-08:00`: the local date and time, seven
   * decimal places of the second, and the offset of the time zone from UTC.
   * `zaffre trace` reads a time in this form only. A `Date` counts
   * milliseconds, so the last four places are always 0.
   */
  static timeText(time: Date): string {
    const offset = -time.getTimezoneOffset();
    const minutes = Math.abs(offset);
    const date = `${padded(time.getFullYear(), 4)}-${padded(time.getMonth() + 1, 2)}-${padded(time.getDate(), 2)}`;
    const clock = `${padded(time.getHours(), 2)}:${padded(time.getMinutes(), 2)}:${padded(time.getSeconds(), 2)}.${padded(time.getMilliseconds(), 3)}0000`;
    return `${date}T${clock}${offset < 0 ? '-' : '+'}${padded(Math.floor(minutes / 60), 2)}:${padded(minutes % 60, 2)}`;
  }

  /** The name of an export made at `time`, e.g. `zaffre-link-20261130-170211.log`. */
  static fileName(time: Date): string {
    const date = `${padded(time.getFullYear(), 4)}${padded(time.getMonth() + 1, 2)}${padded(time.getDate(), 2)}`;
    return `zaffre-link-${date}-${padded(time.getHours(), 2)}${padded(time.getMinutes(), 2)}${padded(time.getSeconds(), 2)}.log`;
  }

  /** Removes the listener from the source and cancels a notification that is waiting. */
  dispose(): void {
    this.enabled = false;
    this.unsubscribe?.();
    this.unsubscribe = null;
    if (this.refresh !== null) clearTimeout(this.refresh);
    this.refresh = null;
  }

  private take(line: IoLine): void {
    const text = utf8Encode(`${LinkCapture.timeText(line.time)} ${line.text}\n`);
    // A line longer than the capacity is not kept, because the export would
    // then be longer than the capacity.
    if (text.length > this.limit) return;
    this.dropUntil(this.limit - text.length);
    this.lines.push(text);
    this.held += text.length;
    if (this.refresh === null) {
      this.refresh = setTimeout(() => {
        this.refresh = null;
        this.notify();
      }, LinkCapture.refreshMs);
    }
  }

  /** Sets the plaintext flag, and adds the listener to the source or removes it. */
  private apply(enabled: boolean): void {
    this.enabled = enabled;
    this.options.current = { ...this.options.current, logPlaintext: enabled };
    if (enabled) {
      this.unsubscribe = this.source((line) => this.take(line));
    } else {
      this.unsubscribe?.();
      this.unsubscribe = null;
    }
  }

  /**
   * Drops the oldest lines until no more than `limit` bytes are held. A
   * dropped line stays in the array until the dropped lines are more than
   * half of it, and the array is then replaced with the lines still held.
   * Removing the first element each time would move every other one.
   */
  private dropUntil(limit: number): void {
    while (this.held > limit) {
      this.held -= this.lines[this.first].length;
      this.first++;
    }
    if (this.first > 1024 && this.first > this.lines.length / 2) {
      this.lines = this.lines.slice(this.first);
      this.first = 0;
    }
  }
}
