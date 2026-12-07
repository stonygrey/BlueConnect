// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { create, fromBinary, toBinary } from '@bufbuild/protobuf';
import {
  FrameType,
  IoLog,
  LinkIdentity,
  LinkSecurity,
  SecurePeripheral,
  SegmentHeader,
  SegmentLink,
  defaultOptions,
  utf8Decode,
  utf8Encode,
  type BlePeripheral,
  type IoLine,
} from '@stonygrey/blueconnect';

import { NoiseProtocol } from '../../../blueconnect/src/__tests__/fakeTorann';
import { LoopbackPipe } from '../../../blueconnect/src/__tests__/pipes';
import type { CredentialStore } from '../data/credentialStore';
import { StoredLinkLogSettings, type LinkLogSettings } from '../data/linkLogSettings';
import { LinkCapture } from '../domain/linkCapture';
import { SessionOptions } from '../domain/sessionOptions';
import { RequestSchema, SetAdvertisingIntervalRequestSchema } from '../generated/application_pb';

jest.mock('@stonygrey/torann', () => jest.requireActual('../../../blueconnect/src/__tests__/fakeTorann'));

/**
 * `LinkCapture`, fed through a source as `IoLog.subscribe` feeds it. A
 * numbered line is a `message` line whose frame starts with its number in
 * four bytes, so that a test can read from the export which lines were kept.
 */
const megabyte = 1024 * 1024;

/** The frame length of a numbered line in the capacity tests. Its line is 4,078 bytes of text. */
const longFrame = 2000;
const timePattern = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}[+-]\d{2}:\d{2}$/;
const linePattern = /^_BLE_IO (message|segment|plain) (read|write)( type=[0-9a-f]{2})?( seq=\d+)?( flags=[a-z+]+)? len=(\d+) hex=([0-9A-F]*)$/;

class MemorySettings implements LinkLogSettings {
  storedEnabled: boolean | null = null;
  storedCapacity: number | null = null;

  async enabled(): Promise<boolean | null> {
    return this.storedEnabled;
  }

  async setEnabled(enabled: boolean): Promise<void> {
    this.storedEnabled = enabled;
  }

  async capacity(): Promise<number | null> {
    return this.storedCapacity;
  }

  async setCapacity(capacity: number): Promise<void> {
    this.storedCapacity = capacity;
  }
}

class MemoryStore implements CredentialStore {
  readonly values = new Map<string, Uint8Array>();

  async get(key: string): Promise<Uint8Array | null> {
    return this.values.get(key) ?? null;
  }

  async set(key: string, value: Uint8Array | null): Promise<void> {
    if (value === null) this.values.delete(key);
    else this.values.set(key, value);
  }
}

/** A source of lines with the shape of `IoLog.subscribe`. */
class Feed {
  readonly listeners = new Set<(line: IoLine) => void>();

  readonly subscribe = (listener: (line: IoLine) => void): (() => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  log(text: string, time = new Date()): void {
    for (const listener of Array.from(this.listeners)) listener({ time, text });
  }
}

/** One line of an export, split at the places `zaffre trace` splits it. */
interface Exported {
  readonly time: string;
  readonly text: string;
  readonly bytes: Uint8Array;
}

let feed: Feed;
let options: SessionOptions;
let settings: MemorySettings;
let capture: LinkCapture;

beforeEach(() => {
  IoLog.sink = () => {};
  feed = new Feed();
  options = new SessionOptions();
  settings = new MemorySettings();
  capture = new LinkCapture(feed.subscribe, options, settings);
});

afterEach(() => {
  capture.dispose();
});

function numbered(number: number, frameLength: number): Uint8Array {
  const frame = new Uint8Array(frameLength);
  new DataView(frame.buffer).setUint32(0, number, true);
  return frame;
}

function logNumbered(number: number, frameLength = 4): void {
  feed.log(IoLog.message('write', 0x02, numbered(number, frameLength)));
}

/** The export, as one parsed line for each line of text. A line that does not have the format fails the test. */
function exported(): Exported[] {
  const text = utf8Decode(capture.export());
  if (text.length === 0) return [];
  expect(text.endsWith('\n')).toBe(true);
  return text
    .slice(0, -1)
    .split('\n')
    .map((line) => {
      const space = line.indexOf(' ');
      const time = line.slice(0, space);
      const rest = line.slice(space + 1);
      expect(time).toMatch(timePattern);
      const match = linePattern.exec(rest);
      if (match === null) throw new Error(`not a line: ${rest}`);
      const hex = match[7];
      expect(hex.length).toBe(Number(match[6]) * 2);
      return { time, text: rest, bytes: Uint8Array.from({ length: hex.length / 2 }, (_, i) => parseInt(hex.slice(i * 2, i * 2 + 2), 16)) };
    });
}

function exportedNumbers(): number[] {
  return exported().map((line) => new DataView(line.bytes.buffer).getUint32(0, true));
}

function range(first: number, last: number): number[] {
  return Array.from({ length: last - first + 1 }, (_, i) => first + i);
}

/** The offset of the local time zone at `time`, as the exported time has it. */
function offsetText(time: Date): string {
  const offset = -time.getTimezoneOffset();
  const minutes = Math.abs(offset);
  return `${offset < 0 ? '-' : '+'}${String(Math.floor(minutes / 60)).padStart(2, '0')}:${String(minutes % 60).padStart(2, '0')}`;
}

test('the switch is on and the capacity is 8 MB until they are set', () => {
  expect(capture.isEnabled).toBe(true);
  expect(capture.capacity).toBe(8 * megabyte);
  expect(capture.used).toBe(0);
  expect(capture.lineCount).toBe(0);
  expect(options.current.logPlaintext).toBe(true);

  logNumbered(1);

  expect(exportedNumbers()).toEqual([1]);
});

test('nothing is kept while the switch is off', async () => {
  await capture.setEnabled(false);
  expect(options.current.logPlaintext).toBe(false);
  expect(feed.listeners.size).toBe(0);

  logNumbered(1);
  logNumbered(2);

  expect(capture.isEnabled).toBe(false);
  expect(capture.used).toBe(0);
  expect(capture.lineCount).toBe(0);
  expect(capture.export()).toHaveLength(0);
});

test('lines are kept in order while the switch is on', () => {
  for (const number of range(1, 5)) logNumbered(number);

  expect(exportedNumbers()).toEqual([1, 2, 3, 4, 5]);
  expect(capture.lineCount).toBe(5);
  expect(capture.used).toBe(capture.export().length);
});

test('turning the switch off keeps the lines and adds no more', async () => {
  logNumbered(1);
  await capture.setEnabled(false);
  logNumbered(2);

  expect(exportedNumbers()).toEqual([1]);
  expect(capture.isEnabled).toBe(false);
  expect(options.current.logPlaintext).toBe(false);

  await capture.setEnabled(true);
  expect(options.current.logPlaintext).toBe(true);
  logNumbered(3);

  expect(exportedNumbers()).toEqual([1, 3]);
});

test('the oldest whole lines are dropped at capacity and the total never exceeds it', async () => {
  const capacity = 2 * megabyte;
  const count = 700;
  await capture.setCapacity(capacity);
  let largest = 0;

  for (const number of range(1, count)) {
    logNumbered(number, longFrame);
    largest = Math.max(largest, capture.used);
  }

  // Every line is the same length, so the lines kept are the newest ones
  // that fit, and one more would not.
  const text = capture.export();
  const lineLength = text.length / capture.lineCount;
  const kept = Math.floor(capacity / lineLength);
  expect(kept).toBeLessThan(count);
  expect(exportedNumbers()).toEqual(range(count - kept + 1, count));
  expect(text.length).toBe(kept * lineLength);
  expect(capture.used).toBe(text.length);
  expect(largest).toBeGreaterThan(capacity - lineLength);
  expect(largest).toBeLessThanOrEqual(capacity);
});

test('lines dropped by the thousand leave the newest lines in order', async () => {
  await capture.setCapacity(2 * megabyte);
  const count = 60_000;
  for (const number of range(1, count)) logNumbered(number);

  // Each line is 86 bytes of text.
  const lineLength = capture.used / capture.lineCount;
  const kept = Math.floor((2 * megabyte) / lineLength);
  expect(kept).toBeLessThan(count - 2048);
  expect(capture.lineCount).toBe(kept);
  expect(exportedNumbers()).toEqual(range(count - kept + 1, count));
});

test('a smaller capacity drops the oldest lines and a larger one drops none', async () => {
  const smaller = 2 * megabyte;
  const count = 700;
  for (const number of range(1, count)) logNumbered(number, longFrame);

  expect(capture.lineCount).toBe(count);
  const lineLength = capture.used / count;

  await capture.setCapacity(smaller);

  const kept = Math.floor(smaller / lineLength);
  expect(capture.capacity).toBe(smaller);
  expect(capture.used).toBe(kept * lineLength);
  expect(capture.lineCount).toBe(kept);
  expect(exportedNumbers()).toEqual(range(count - kept + 1, count));

  await capture.setCapacity(32 * megabyte);

  expect(capture.capacity).toBe(32 * megabyte);
  expect(capture.used).toBe(kept * lineLength);
  expect(capture.lineCount).toBe(kept);
});

test('a line longer than the capacity is not kept', async () => {
  await capture.setCapacity(2 * megabyte);
  logNumbered(1);
  logNumbered(2, megabyte + 1);

  expect(exportedNumbers()).toEqual([1]);
});

test('each of the five capacities is taken and any other is refused', async () => {
  expect(LinkCapture.capacities).toEqual([2 * megabyte, 4 * megabyte, 8 * megabyte, 16 * megabyte, 32 * megabyte]);
  for (const capacity of LinkCapture.capacities) {
    await capture.setCapacity(capacity);
    expect(capture.capacity).toBe(capacity);
  }

  await expect(capture.setCapacity(megabyte)).rejects.toBeInstanceOf(RangeError);
  await expect(capture.setCapacity(6 * megabyte)).rejects.toBeInstanceOf(RangeError);
  expect(capture.capacity).toBe(32 * megabyte);
  expect(settings.storedCapacity).toBe(32 * megabyte);
});

test('clear empties it', () => {
  logNumbered(1);
  logNumbered(2);

  capture.clear();

  expect(capture.isEnabled).toBe(true);
  expect(capture.used).toBe(0);
  expect(capture.lineCount).toBe(0);
  expect(capture.export()).toHaveLength(0);

  logNumbered(3);

  expect(exportedNumbers()).toEqual([3]);
});

test('an exported line is the time, a space, the line, and a line feed', () => {
  const time = new Date(2026, 10, 30, 17, 2, 11, 108);
  feed.log(IoLog.plain('write', Uint8Array.of(0x08, 0x01)), time);

  expect(utf8Decode(capture.export())).toBe(`2026-11-30T17:02:11.1080000${offsetText(time)} _BLE_IO plain write len=2 hex=0801\n`);
});

test('every kind of line is exported with its time and its text', () => {
  const lines = [
    IoLog.plain('write', Uint8Array.of(0x08, 0x01)),
    IoLog.message('write', 0x02, Uint8Array.of(0x02, 0xaa, 0xbb)),
    IoLog.segment('write', 3, SegmentHeader.start | SegmentHeader.end, Uint8Array.of(0x33, 0x02, 0xaa, 0xbb)),
    IoLog.segment('read', 4, SegmentHeader.start, Uint8Array.of(0x41, 0x02)),
  ];
  const times = lines.map((_, i) => new Date(2026, 11, 1, 9, 5, 7, 40 + i));
  lines.forEach((line, i) => feed.log(line, times[i]));

  const kept = exported();
  expect(kept.map((line) => line.text)).toEqual(lines);
  expect(kept.map((line) => line.time)).toEqual(times.map((time) => LinkCapture.timeText(time)));
  // The time has the offset of the time zone, so it names the instant. A
  // Date parses three decimal places, so the four zeros are left out.
  expect(kept.map((line) => new Date(line.time.replace(/0000(?=[+-])/, '')).getTime())).toEqual(times.map((time) => time.getTime()));
});

test('the time has seven decimal places and the offset of the time zone', () => {
  const winter = new Date(2026, 0, 2, 3, 4, 5, 0);
  const summer = new Date(2026, 6, 2, 13, 14, 15, 7);
  expect(LinkCapture.timeText(winter)).toBe(`2026-01-02T03:04:05.0000000${offsetText(winter)}`);
  expect(LinkCapture.timeText(summer)).toBe(`2026-07-02T13:14:15.0070000${offsetText(summer)}`);
  expect(LinkCapture.timeText(summer)).toMatch(timePattern);
});

test('the file name has the date and the time of the export', () => {
  expect(LinkCapture.fileName(new Date(2026, 10, 30, 17, 2, 11))).toBe('zaffre-link-20261130-170211.log');
  expect(LinkCapture.fileName(new Date(2026, 0, 2, 3, 4, 5))).toBe('zaffre-link-20260102-030405.log');
});

test('the usage line has the text held, the capacity, and the line count', async () => {
  expect(capture.usageText).toBe('0 KB of 8 MB used, 0 lines');

  logNumbered(1);
  expect(capture.usageText).toBe('0 KB of 8 MB used, 1 line');

  // 200 lines of 4,078 bytes are 815,600 bytes, and 300 are 1,223,400.
  capture.clear();
  for (const number of range(1, 200)) logNumbered(number, longFrame);
  expect(capture.usageText).toBe('796 KB of 8 MB used, 200 lines');
  for (const number of range(201, 300)) logNumbered(number, longFrame);
  expect(capture.usageText).toBe('1.2 MB of 8 MB used, 300 lines');

  await capture.setCapacity(32 * megabyte);
  for (const number of range(301, 1500)) logNumbered(number, longFrame);
  expect(capture.usageText).toBe('5.8 MB of 32 MB used, 1,500 lines');
});

test('the lines that arrive within the refresh time are reported by one notification', () => {
  jest.useFakeTimers();
  try {
    let notified = 0;
    capture.subscribe(() => notified++);

    logNumbered(1);
    logNumbered(2);
    logNumbered(3);
    expect(capture.lineCount).toBe(3);
    expect(notified).toBe(0);

    jest.advanceTimersByTime(LinkCapture.refreshMs);
    expect(notified).toBe(1);

    jest.advanceTimersByTime(10 * LinkCapture.refreshMs);
    expect(notified).toBe(1);

    logNumbered(4);
    jest.advanceTimersByTime(LinkCapture.refreshMs);
    expect(notified).toBe(2);

    // Clear reports at once.
    capture.clear();
    expect(notified).toBe(3);
  } finally {
    jest.useRealTimers();
  }
});

test('the switch and the capacity are stored when they change', async () => {
  expect(settings.storedEnabled).toBeNull();
  expect(settings.storedCapacity).toBeNull();

  await capture.setEnabled(false);
  await capture.setCapacity(16 * megabyte);

  expect(settings.storedEnabled).toBe(false);
  expect(settings.storedCapacity).toBe(16 * megabyte);
});

test('load applies the stored switch and capacity', async () => {
  settings.storedEnabled = false;
  settings.storedCapacity = 4 * megabyte;
  let notified = 0;
  capture.subscribe(() => notified++);

  await capture.load();

  expect(capture.isEnabled).toBe(false);
  expect(capture.capacity).toBe(4 * megabyte);
  expect(options.current.logPlaintext).toBe(false);
  expect(notified).toBe(1);
  logNumbered(1);
  expect(capture.export()).toHaveLength(0);
});

test('load with nothing stored leaves the switch on and the capacity at 8 MB', async () => {
  await capture.load();

  expect(capture.isEnabled).toBe(true);
  expect(capture.capacity).toBe(8 * megabyte);
  expect(options.current.logPlaintext).toBe(true);
});

test('load does not apply a stored capacity that is not one of the five', async () => {
  settings.storedCapacity = 6 * megabyte;

  await capture.load();

  expect(capture.capacity).toBe(8 * megabyte);
});

test('the stored settings are text in the credential store', async () => {
  const store = new MemoryStore();
  const stored = new StoredLinkLogSettings(store);
  expect(await stored.enabled()).toBeNull();
  expect(await stored.capacity()).toBeNull();

  await stored.setEnabled(false);
  await stored.setCapacity(16 * megabyte);

  expect(utf8Decode(store.values.get('zaffre.linklog.enabled')!)).toBe('false');
  expect(utf8Decode(store.values.get('zaffre.linklog.capacity')!)).toBe('16777216');
  expect(await new StoredLinkLogSettings(store).enabled()).toBe(false);
  expect(await new StoredLinkLogSettings(store).capacity()).toBe(16 * megabyte);

  await stored.setEnabled(true);
  expect(await stored.enabled()).toBe(true);

  await store.set('zaffre.linklog.enabled', utf8Encode('yes'));
  await store.set('zaffre.linklog.capacity', utf8Encode('8 MB'));
  await expect(stored.enabled()).rejects.toThrow("The stored link log switch is 'yes'.");
  await expect(stored.capacity()).rejects.toThrow("The stored link log capacity is '8 MB'.");
});

test('the options keep their other values when the flag is set', async () => {
  const custom = new SessionOptions();
  custom.current = { ...defaultOptions, commandTimeoutMs: 3_000 };
  const other = new LinkCapture(feed.subscribe, custom, new MemorySettings());
  expect(custom.current).toEqual({ ...defaultOptions, commandTimeoutMs: 3_000, logPlaintext: true });
  await other.setEnabled(false);
  expect(custom.current).toEqual({ ...defaultOptions, commandTimeoutMs: 3_000, logPlaintext: false });
  other.dispose();
});

/**
 * A responder on the far end of `pipe`. It completes the XX handshake, then
 * answers each request with the device's id and status in front of the
 * request's own fields. After it has answered `Close`, which is field 104 of
 * a request, it waits `closeDelayMs` and disconnects `app`, the other end of
 * the pipe. The firmware does the same after `CLOSE_DELAY_MS`.
 */
const closeDelayMs = 10;

async function serve(pipe: BlePeripheral, app: LoopbackPipe): Promise<void> {
  const segments = new SegmentLink(pipe, SecurePeripheral.maxFrame);
  const protocol = NoiseProtocol.parse('Noise_XX_25519_AESGCM_SHA256');
  const responder = protocol.createHandshake({ initiator: false, localStatic: protocol.createKeyPair(Uint8Array.from({ length: 32 }, (_, i) => 0xff - i)) });
  responder.readMessage(FrameType.split(await segments.read())[1]);
  await segments.write(FrameType.bundle(FrameType.handshake, responder.writeMessage().message));
  const transport = responder.readMessage(FrameType.split(await segments.read())[1]).transport!;
  for (;;) {
    const plaintext = transport.readMessage(FrameType.split(await segments.read())[1]);
    // Field 1 of a request is its id, a varint below 128 here: two bytes.
    const head = Uint8Array.of(0x08, plaintext[1], 0x10, 0x00);
    await segments.write(FrameType.bundle(FrameType.encrypted, transport.writeMessage(Uint8Array.from([...head, ...plaintext.subarray(2)]))));
    if (plaintext[2] === 0xc2 && plaintext[3] === 0x06) setTimeout(() => app.dropped(), closeDelayMs);
  }
}

/** SetAdvertisingInterval with 250 ms, encoded without its id. */
const setInterval250 = toBinary(
  RequestSchema,
  create(RequestSchema, { op: { case: 'setAdvertisingInterval', value: create(SetAdvertisingIntervalRequestSchema, { intervalMs: 250 }) } })
);

/** Sends `setInterval250` and checks that the reply ends with the same fields. */
async function sendAndCompare(peripheral: SecurePeripheral): Promise<void> {
  const reply = await peripheral.send(setInterval250);
  expect(reply.subarray(reply.length - setInterval250.length)).toEqual(setInterval250);
}

function session(sessionOptions: SessionOptions): SecurePeripheral {
  const [a, b] = LoopbackPipe.pair(20);
  serve(b, a).catch(() => undefined);
  return new SecurePeripheral(a, sessionOptions.current, new LinkSecurity(LinkIdentity.generate(), null));
}

test('a session opened while the switch is on has its plaintext in the export', async () => {
  const sessionOptions = new SessionOptions();
  const log = new LinkCapture(IoLog.subscribe, sessionOptions, new MemorySettings());
  capture.dispose();
  capture = log;

  const peripheral = session(sessionOptions);
  await sendAndCompare(peripheral);
  await peripheral.close();

  const plain = exported().filter((line) => line.text.includes(' plain '));
  expect(plain.map((line) => line.text)).toEqual([
    // Request { id: 1, set_advertising_interval { interval_ms: 250 } }, and the response with status OK in front of the same field.
    '_BLE_IO plain write len=7 hex=0801320308FA01',
    '_BLE_IO plain read len=9 hex=08011000320308FA01',
    // Request { id: 2, close {} }, which ends the session, and its response.
    '_BLE_IO plain write len=5 hex=0802C20600',
    '_BLE_IO plain read len=7 hex=08021000C20600',
  ]);
  expect(exported().some((line) => line.text.startsWith('_BLE_IO message write type=02 '))).toBe(true);
  expect(exported().some((line) => line.text.startsWith('_BLE_IO segment read '))).toBe(true);
});

test('a session opened after the switch is turned off logs no plaintext', async () => {
  const sessionOptions = new SessionOptions();
  const log = new LinkCapture(IoLog.subscribe, sessionOptions, new MemorySettings());
  capture.dispose();
  capture = log;
  const logged: string[] = [];
  const remove = IoLog.subscribe((line) => logged.push(line.text));
  await log.setEnabled(false);

  const peripheral = session(sessionOptions);
  await sendAndCompare(peripheral);
  await peripheral.close();
  remove();

  expect(logged.some((text) => text.includes(' message '))).toBe(true);
  expect(logged.some((text) => text.includes(' plain '))).toBe(false);
  expect(log.export()).toHaveLength(0);
});
