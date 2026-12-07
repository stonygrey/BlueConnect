// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { create, fromBinary, toBinary } from '@bufbuild/protobuf';

import { defaultOptions } from '../abstractions/blueConnectOptions';
import { BleTimeoutError, LinkSecurityError } from '../abstractions/errors';
import { IoLog } from '../core/ioLog';
import { SegmentLink } from '../core/segmentLink';
import { AckResponseSchema, McuMgrResponseSchema, RequestSchema, ResponseSchema, Status, type Request, type Response } from '../generated/link_pb';
import { FrameType } from '../secure/frameType';
import { LinkIdentity, LinkSecurity } from '../secure/linkProtocol';
import { CommandError, SecurePeripheral } from '../link/securePeripheral';
import { NoiseProtocol } from './fakeTorann';
import { LoopbackPipe } from './pipes';

jest.mock('@stonygrey/torann', () => jest.requireActual('./fakeTorann'));

/**
 * The command layer end to end over a loopback pipe: framing, segmentation,
 * ids, status mapping, and the timeout, against a scripted device that
 * speaks the fake Torann's handshake.
 */
beforeAll(() => {
  IoLog.sink = () => {};
});

const tagLength = 16;

/**
 * The responder: completes the handshake, then answers each request with
 * `answer`'s encoded response, or stays silent when it returns null. `raw` is
 * the request as it was received, which an application request needs, because
 * the link's `Request` decodes only the id of one.
 *
 * Before it answers `Close`, it calls `onClose` with the app's end of the
 * pipe. Without `onClose` it disconnects that end, as the firmware ends the
 * connection after `Close`.
 */
class FakeDevice {
  readonly segments: SegmentLink;
  readonly requests: number[] = [];
  /** The command of each request, in order; undefined for an application request. */
  readonly commands: Request['op']['case'][] = [];
  /** How many handshake frames the device has read. */
  handshakeFrames = 0;
  readonly staticKey = Uint8Array.from({ length: 32 }, (_, i) => i + 1);

  constructor(
    pipe: LoopbackPipe,
    private readonly app: LoopbackPipe,
    private readonly answer: (request: Request, raw: Uint8Array) => Uint8Array | null,
    private readonly onClose: (app: LoopbackPipe) => void = (end) => end.dropped()
  ) {
    this.segments = new SegmentLink(pipe, SecurePeripheral.maxFrame);
  }

  async run(pinned: boolean): Promise<void> {
    const responder = NoiseProtocol.parse(pinned ? 'Noise_IK_25519_AESGCM_SHA256' : 'Noise_XX_25519_AESGCM_SHA256').createHandshake({
      initiator: false,
      localStatic: NoiseProtocol.parse('Noise_XX_25519_AESGCM_SHA256').createKeyPair(this.staticKey.map((b) => ~b & 0xff)),
    });
    let transport = null as ReturnType<typeof responder.writeMessage>['transport'];
    const message1 = await this.readFrame(FrameType.handshake);
    responder.readMessage(message1);
    const reply = responder.writeMessage();
    await this.segments.write(FrameType.bundle(FrameType.handshake, reply.message));
    transport = reply.transport;
    if (!pinned) {
      const message3 = await this.readFrame(FrameType.handshake);
      transport = responder.readMessage(message3).transport;
    }
    for (;;) {
      const sealed = await this.readFrame(FrameType.encrypted);
      const plaintext = transport!.readMessage(sealed);
      const request = fromBinary(RequestSchema, plaintext);
      this.requests.push(request.id);
      this.commands.push(request.op.case);
      if (request.op.case === 'close') this.onClose(this.app);
      const response = this.answer(request, plaintext);
      if (response === null) continue;
      await this.segments.write(FrameType.bundle(FrameType.encrypted, transport!.writeMessage(response)));
    }
  }

  private async readFrame(type: number): Promise<Uint8Array> {
    const [actual, payload] = FrameType.split(await this.segments.read());
    if (actual !== type) throw new Error(`frame type ${actual}`);
    if (type === FrameType.handshake) this.handshakeFrames++;
    return payload;
  }
}

function ok(id: number, result: Response['result'] = { case: undefined }): Uint8Array {
  return toBinary(ResponseSchema, create(ResponseSchema, { id, status: Status.OK, result }));
}

/**
 * An application request with one field: number 4, holding `content`. The
 * library does not decode it, so the content is not a message.
 */
function applicationRequest(content: Uint8Array): Uint8Array {
  const out = [0x22];
  let length = content.length;
  while (length >= 0x80) {
    out.push((length & 0x7f) | 0x80);
    length >>>= 7;
  }
  out.push(length);
  return Uint8Array.from([...out, ...content]);
}

/** Answers an application request with the device's id and status in front of the request's own fields. */
function echoFields(request: Request, raw: Uint8Array): Uint8Array {
  const prefix = toBinary(RequestSchema, create(RequestSchema, { id: request.id })).length;
  return Uint8Array.from([...ok(request.id), ...raw.subarray(prefix)]);
}

function setup(
  answer: ConstructorParameters<typeof FakeDevice>[2],
  pinned = false,
  commandTimeoutMs = 10_000,
  onClose?: ConstructorParameters<typeof FakeDevice>[3]
) {
  const [a, b] = LoopbackPipe.pair(20);
  const device = new FakeDevice(b, a, answer, onClose);
  device.run(pinned).catch(() => undefined);
  const identity = LinkIdentity.generate();
  const security = new LinkSecurity(identity, pinned ? device.staticKey : null);
  const peripheral = new SecurePeripheral(a, { ...defaultOptions, commandTimeoutMs }, security);
  return { device, peripheral, pipe: a };
}

const ack: Response['result'] = { case: 'ack', value: create(AckResponseSchema) };

/** A session whose device acknowledges every command, and calls `onClose` before it answers `Close`. */
function setupClosing(onClose: (app: LoopbackPipe) => void, answer: ConstructorParameters<typeof FakeDevice>[2] = (request) => ok(request.id, ack)) {
  return setup(answer, false, 10_000, onClose);
}

async function timeClose(peripheral: SecurePeripheral): Promise<number> {
  const began = performance.now();
  await peripheral.close();
  return performance.now() - began;
}

/** `setTimeout` may run this much short of its delay. */
const timerToleranceMs = 20;

test('close sends Close last and returns when the device disconnects', async () => {
  const { device, peripheral, pipe } = setupClosing((app) => app.dropped());
  await peripheral.unregister();
  const elapsed = await timeClose(peripheral);
  expect(device.commands).toEqual(['unregisterClient', 'close']);
  // The device had disconnected, so the pipe was not connected when it was closed.
  expect(pipe.connectedAtClose).toBe(false);
  expect(elapsed).toBeLessThan(SecurePeripheral.closeTimeoutMs);
});

test('close returns when the disconnection fails the request', async () => {
  const { peripheral, pipe } = setupClosing((app) => app.droppedDuringRead());
  await peripheral.establish();
  const elapsed = await timeClose(peripheral);
  expect(pipe.connectedAtClose).toBe(false);
  expect(elapsed).toBeLessThan(SecurePeripheral.closeTimeoutMs);
});

test('close does not wait when the device refuses Close', async () => {
  const { device, peripheral, pipe } = setupClosing(
    () => {},
    (request) => toBinary(ResponseSchema, create(ResponseSchema, { id: request.id, status: Status.UNKNOWN_OP }))
  );
  await peripheral.establish();
  const elapsed = await timeClose(peripheral);
  expect(device.commands).toEqual(['close']);
  expect(pipe.connectedAtClose).toBe(true);
  expect(elapsed).toBeLessThan(SecurePeripheral.closeTimeoutMs);
});

test('close waits for the timeout when the device stays connected', async () => {
  const { peripheral, pipe } = setupClosing(() => {});
  await peripheral.establish();
  const elapsed = await timeClose(peripheral);
  expect(pipe.connectedAtClose).toBe(true);
  expect(elapsed).toBeGreaterThanOrEqual(SecurePeripheral.closeTimeoutMs - timerToleranceMs);
});

test('close sends nothing before the handshake', async () => {
  const { device, peripheral, pipe } = setupClosing(() => {});
  await peripheral.close();
  expect(pipe.connectedAtClose).toBe(true);
  expect(device.commands).toEqual([]);
  expect(device.handshakeFrames).toBe(0);
});

test('an application request round trips through XX, segmentation, and the sealed frames', async () => {
  const { device, peripheral } = setup(echoFields);
  const request = applicationRequest(Uint8Array.from({ length: 1536 }, (_, i) => (i * 7) & 0xff));
  const reply = await peripheral.send(request);
  // The device's id and status are in front of the application's fields.
  expect(reply.subarray(reply.length - request.length)).toEqual(request);
  expect(fromBinary(ResponseSchema, reply).status).toBe(Status.OK);
  expect(peripheral.remoteStaticKey).toEqual(device.staticKey);
  expect(device.requests).toEqual([1]);
  await peripheral.close();
});

test('establish runs the handshake before a command', async () => {
  const { device, peripheral } = setup(() => null);
  await peripheral.establish();
  expect(peripheral.remoteStaticKey).toEqual(device.staticKey);
  expect(device.requests).toEqual([]);
  await peripheral.close();
});

test('IK is used when a device key is pinned, and commands carry increasing ids', async () => {
  const { device, peripheral } = setup((request, raw) => (request.op.case === 'unregisterClient' ? ok(request.id, ack) : echoFields(request, raw)), true);
  await peripheral.send(applicationRequest(Uint8Array.of(1)));
  await peripheral.send(applicationRequest(Uint8Array.of(2)));
  await peripheral.unregister();
  expect(device.requests).toEqual([1, 2, 3]);
  await peripheral.close();
});

test('a status other than OK becomes a CommandError with the detail', async () => {
  const { peripheral } = setup((request) => toBinary(ResponseSchema, create(ResponseSchema, { id: request.id, status: Status.UNAUTHENTICATED, detail: 'not confirmed' })));
  const failure = peripheral.register('low');
  await expect(failure).rejects.toBeInstanceOf(CommandError);
  await expect(failure).rejects.toMatchObject({ status: Status.UNAUTHENTICATED, detail: 'not confirmed' });
  await expect(failure).rejects.toThrow('STATUS_UNAUTHENTICATED (not confirmed)');
  await peripheral.close();
});

test('a status other than OK fails an application request', async () => {
  const { peripheral } = setup((request) => toBinary(ResponseSchema, create(ResponseSchema, { id: request.id, status: Status.PERMISSION_DENIED, detail: 'high privilege required' })));
  await expect(peripheral.send(applicationRequest(Uint8Array.of(1)))).rejects.toMatchObject({ status: Status.PERMISSION_DENIED, detail: 'high privilege required' });
  await peripheral.close();
});

test('a response with another id is dropped', async () => {
  // The device answers with an id that no request has, and then with
  // nothing, so the command ends in its timeout.
  const { peripheral } = setup((request) => ok(request.id + 100, ack), false, 300);
  await expect(peripheral.unregister()).rejects.toBeInstanceOf(BleTimeoutError);
  await peripheral.close();
});

test('a silent device ends in a timeout and the link closes', async () => {
  const { peripheral } = setup(() => null, false, 100);
  await expect(peripheral.unregister()).rejects.toBeInstanceOf(BleTimeoutError);
  await expect(peripheral.unregister()).rejects.toThrow();
  await peripheral.close();
});

test('an unexpected result kind is a transport failure', async () => {
  const { peripheral } = setup((request) => ok(request.id, ack));
  await expect(peripheral.mcuMgr(Uint8Array.of(0))).rejects.toThrow('The response carried ack where mcumgr was expected.');
  await peripheral.close();
});

test('an MCUmgr frame is returned from the response', async () => {
  const { peripheral } = setup((request) =>
    request.op.case === 'mcumgr' ? ok(request.id, { case: 'mcumgr', value: create(McuMgrResponseSchema, { frame: request.op.value.frame }) }) : null
  );
  expect(await peripheral.mcuMgr(Uint8Array.of(1, 2, 3))).toEqual(Uint8Array.of(1, 2, 3));
  await peripheral.close();
});

test('a forged sealed frame fails authentication', async () => {
  const [a, b] = LoopbackPipe.pair(20);
  const responder = new SegmentLink(b, SecurePeripheral.maxFrame);
  const peripheral = new SecurePeripheral(a, defaultOptions, new LinkSecurity(LinkIdentity.generate(), null));
  const run = (async () => {
    FrameType.split(await responder.read());
    const reply = NoiseProtocol.parse('Noise_XX_25519_AESGCM_SHA256').createHandshake({ initiator: false, localStatic: NoiseProtocol.parse('Noise_XX_25519_AESGCM_SHA256').generateKeyPair() });
    reply.readMessage(new Uint8Array(32));
    await responder.write(FrameType.bundle(FrameType.handshake, reply.writeMessage().message));
    await responder.read();
    await responder.read();
    const forged = new Uint8Array(8 + tagLength).fill(0xee);
    await responder.write(FrameType.bundle(FrameType.encrypted, forged));
  })();
  await expect(peripheral.unregister()).rejects.toBeInstanceOf(LinkSecurityError);
  await run;
  await peripheral.close();
});
