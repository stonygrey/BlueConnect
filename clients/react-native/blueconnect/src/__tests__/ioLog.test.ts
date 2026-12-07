// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { create, fromBinary, toBinary } from '@bufbuild/protobuf';

import { defaultOptions } from '../abstractions/blueConnectOptions';
import { IoLog, type IoLine } from '../core/ioLog';
import { SegmentLink } from '../core/segmentLink';
import { RequestSchema, ResponseSchema, Status } from '../generated/link_pb';
import { SecurePeripheral } from '../link/securePeripheral';
import { FrameType } from '../secure/frameType';
import { LinkIdentity, LinkSecurity } from '../secure/linkProtocol';
import { NoiseProtocol } from './fakeTorann';
import { LoopbackPipe } from './pipes';

jest.mock('@stonygrey/torann', () => jest.requireActual('./fakeTorann'));

/**
 * The `plain` line and the listeners of `IoLog.subscribe`, read while a
 * session runs against a responder on a loopback pipe. The responder's
 * `SegmentLink` logs to the same listeners, so a test reads the `message` and
 * `plain` lines, which only the central's `SecureLink` logs.
 */
const sunk: string[] = [];

beforeEach(() => {
  sunk.length = 0;
  IoLog.sink = (line) => {
    sunk.push(line);
  };
});

const tagLength = 16;

/** Completes the XX handshake, then answers each request with the device's id and status in front of the request's own fields. */
async function serve(pipe: LoopbackPipe): Promise<void> {
  const segments = new SegmentLink(pipe, SecurePeripheral.maxFrame);
  const protocol = NoiseProtocol.parse('Noise_XX_25519_AESGCM_SHA256');
  const responder = protocol.createHandshake({ initiator: false, localStatic: protocol.createKeyPair(Uint8Array.from({ length: 32 }, (_, i) => 0xff - i)) });
  responder.readMessage(FrameType.split(await segments.read())[1]);
  await segments.write(FrameType.bundle(FrameType.handshake, responder.writeMessage().message));
  const transport = responder.readMessage(FrameType.split(await segments.read())[1]).transport!;
  for (;;) {
    const plaintext = transport.readMessage(FrameType.split(await segments.read())[1]);
    const id = fromBinary(RequestSchema, plaintext).id;
    const prefix = toBinary(RequestSchema, create(RequestSchema, { id })).length;
    const response = Uint8Array.from([...toBinary(ResponseSchema, create(ResponseSchema, { id, status: Status.OK })), ...plaintext.subarray(prefix)]);
    await segments.write(FrameType.bundle(FrameType.encrypted, transport.writeMessage(response)));
  }
}

function setup(logPlaintext?: boolean): SecurePeripheral {
  const [a, b] = LoopbackPipe.pair(20);
  serve(b).catch(() => undefined);
  const options = logPlaintext === undefined ? defaultOptions : { ...defaultOptions, logPlaintext };
  return new SecurePeripheral(a, options, new LinkSecurity(LinkIdentity.generate(), null));
}

/** The `message` lines of sealed frames and the `plain` lines, which are the lines of the requests and responses. */
function exchanged(lines: IoLine[]): string[] {
  return lines.map((line) => line.text).filter((text) => text.includes(' plain ') || text.includes(' type=02 '));
}

/** Field 4 of an application request, holding two bytes. */
const request = Uint8Array.of(0x22, 0x02, 0x68, 0x69);

test('the plain line has the direction, the length, and uppercase hex', () => {
  expect(IoLog.plain('write', Uint8Array.of(0x08, 0x01, 0xab))).toBe('_BLE_IO plain write len=3 hex=0801AB');
  expect(IoLog.plain('read', new Uint8Array(0))).toBe('_BLE_IO plain read len=0 hex=');
});

test('logPlaintext is on in the default options', () => {
  expect(defaultOptions.logPlaintext).toBe(true);
});

test('a line logged with io goes to the sink and to every listener, with its time', () => {
  const first: IoLine[] = [];
  const second: IoLine[] = [];
  const removeFirst = IoLog.subscribe((line) => first.push(line));
  const removeSecond = IoLog.subscribe((line) => second.push(line));
  const before = Date.now();
  IoLog.io(IoLog.plain('write', Uint8Array.of(1)));
  IoLog.io(IoLog.message('write', 0x02, Uint8Array.of(2, 3)));
  const after = Date.now();

  const texts = ['_BLE_IO plain write len=1 hex=01', '_BLE_IO message write type=02 len=2 hex=0203'];
  expect(sunk).toEqual(texts);
  expect(first.map((line) => line.text)).toEqual(texts);
  expect(second).toEqual(first);
  for (const line of first) {
    expect(line.time.getTime()).toBeGreaterThanOrEqual(before);
    expect(line.time.getTime()).toBeLessThanOrEqual(after);
  }

  // A listener that was removed is called no more.
  removeFirst();
  IoLog.io(IoLog.plain('read', Uint8Array.of(4)));
  expect(first).toHaveLength(2);
  expect(second).toHaveLength(3);
  removeSecond();
});

test('a line that is not an io line goes to the sink only', () => {
  const lines: IoLine[] = [];
  const remove = IoLog.subscribe((line) => lines.push(line));
  IoLog.info('Secure link established.');
  IoLog.warn('Connect attempt 1 failed.');
  IoLog.debug('Ignoring frame type 3.');
  remove();
  expect(sunk).toHaveLength(3);
  expect(lines).toEqual([]);
});

test('a session created with logPlaintext logs each request and response', async () => {
  const lines: IoLine[] = [];
  const remove = IoLog.subscribe((line) => lines.push(line));
  const peripheral = setup(true);
  const reply = await peripheral.send(request);
  remove();

  // The request id 1 is in front of the request.
  const sent = Uint8Array.of(0x08, 0x01, ...request);
  const texts = exchanged(lines);
  expect(texts).toHaveLength(4);
  expect(texts[0]).toBe(IoLog.plain('write', sent));
  expect(texts[1].startsWith(`_BLE_IO message write type=02 len=${1 + sent.length + tagLength} `)).toBe(true);
  expect(texts[2].startsWith(`_BLE_IO message read type=02 len=${1 + reply.length + tagLength} `)).toBe(true);
  expect(texts[3]).toBe(IoLog.plain('read', reply));

  // The handshake has message lines and no plain line. A write is logged as
  // plain, message, segment, and a read as segment, message, plain.
  const all = lines.map((line) => line.text);
  expect(all.filter((text) => text.includes(' message ') && text.includes(' type=01 '))).toHaveLength(3);
  expect(all.filter((text) => text.includes(' plain '))).toHaveLength(2);
  expect(all[all.indexOf(texts[1]) + 1].startsWith('_BLE_IO segment write ')).toBe(true);
  expect(all[all.indexOf(texts[2]) - 1].startsWith('_BLE_IO segment read ')).toBe(true);
  // The sink also has the line that reports the handshake, which is not a `_BLE_IO` line.
  expect(sunk.filter((line) => line.startsWith(IoLog.prefix))).toEqual(all);
  await peripheral.close();
});

test('a session created with logPlaintext false logs no plain line', async () => {
  const lines: IoLine[] = [];
  const remove = IoLog.subscribe((line) => lines.push(line));
  const peripheral = setup(false);
  await peripheral.send(request);
  await peripheral.send(request);
  remove();

  const texts = exchanged(lines);
  expect(texts).toHaveLength(4);
  expect(texts.every((text) => text.includes(' message '))).toBe(true);
  await peripheral.close();
});
