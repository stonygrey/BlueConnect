// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { create, enumToJson, fromBinary, toBinary } from '@bufbuild/protobuf';

import type { BlePeripheral } from '../abstractions/blePeripheral';
import type { BlueConnectOptions } from '../abstractions/blueConnectOptions';
import { BleTimeoutError, BleTransportError, BlueConnectError, InvalidStateError } from '../abstractions/errors';
import { AsyncGate } from '../core/asyncGate';
import { IoLog } from '../core/ioLog';
import { DeadlineExceeded, withTimeout } from '../core/timeout';
import {
  CloseRequestSchema,
  EnrollRequestSchema,
  McuMgrRequestSchema,
  RegisterRequestSchema,
  RequestSchema,
  ResponseSchema,
  Status,
  StatusSchema,
  UnregisterRequestSchema,
  type Request,
  type Response,
} from '../generated/link_pb';
import { LinkProtocol, type LinkSecurity } from '../secure/linkProtocol';
import { SecureLink } from '../secure/secureLink';
import { privilegeToProto, type PrivilegeLevel } from './privilege';

type ResultCase = NonNullable<Response['result']['case']>;

/** The device answered a command with a status other than OK. */
export class CommandError extends BlueConnectError {
  readonly detail: string | null;

  constructor(
    readonly status: Status,
    detail: string | null | undefined
  ) {
    const text = detail ? detail : null;
    super(`The device rejected the request: ${String(enumToJson(StatusSchema, status))}${text ? ` (${text})` : ''}`);
    this.name = 'CommandError';
    this.detail = text;
  }
}

/**
 * The link commands of `proto/link.proto` over a secure link, and `send` for
 * the application's own commands. One command runs at a time. Each request
 * has a new id, and the response with that id is awaited for
 * `BlueConnectOptions.commandTimeoutMs`.
 */
export class SecurePeripheral {
  /**
   * Cap on a reassembled GATT message. The value is arbitrary and specific to
   * this implementation; it is not negotiated, so it must equal the firmware's
   * `SEG_MAX_MESSAGE` and the two should be kept in sync.
   */
  static readonly maxFrame = 2304;
  static readonly maxEncodedRequest = SecurePeripheral.maxFrame - 1 - LinkProtocol.tagLength;

  /**
   * Longer than the firmware's 30 s registration window (`REGISTRATION_WINDOW_SECONDS`), an
   * arbitrary implementation value. The two should be kept in sync, so that the
   * app is still waiting when the device answers at the end of the window.
   */
  static readonly registerTimeoutMs = 40_000;

  /** The longest MCUmgr frame the device accepts or returns (`DFU_FRAME_MAX` in dfu.h). */
  static readonly maxMcuMgrFrame = 2048;

  /**
   * Longer than the 30 s the firmware waits for MCUmgr's reply
   * (`DFU_REPLY_SECONDS` in dfu.c), so that the app is still waiting when the
   * device reports that MCUmgr did not reply.
   */
  static readonly mcuMgrTimeoutMs = 40_000;

  /**
   * How long `close` waits, from the moment it sends `Close`, for the device
   * to disconnect. The firmware disconnects `CLOSE_DELAY_MS` (gatt_service.c)
   * after its response.
   */
  static readonly closeTimeoutMs = 1_000;

  private readonly link: SecureLink;
  private readonly commandTimeoutMs: number;
  private readonly gate = new AsyncGate();
  private nextId = 0;
  private closed = false;

  constructor(
    readonly peripheral: BlePeripheral,
    options: BlueConnectOptions,
    security: LinkSecurity
  ) {
    this.commandTimeoutMs = options.commandTimeoutMs;
    this.link = new SecureLink(peripheral, SecurePeripheral.maxFrame, security, options.logPlaintext);
  }

  /** The device's proven static key once a session has been established. */
  get remoteStaticKey(): Uint8Array | null {
    return this.link.remoteStaticKey;
  }

  /** Runs the Noise handshake now. Without this call, the first command after connecting runs it. */
  establish(): Promise<void> {
    if (this.closed) {
      throw new InvalidStateError('The peripheral has been closed.');
    }
    return this.gate.withLock(() => this.link.establish());
  }

  /**
   * Sends one application request and returns the device's response.
   * `request` is an encoded `Request` of the application's .proto file, and
   * the return value is an encoded `Response` of that file. This class does
   * not decode either one. It adds the request id in front of the request,
   * and reads the id, status and detail from the response. Those are fields
   * 1 to 3, which the application's file reserves along with 100 to 199.
   */
  async send(request: Uint8Array): Promise<Uint8Array> {
    return (await this.exchange(request, this.commandTimeoutMs)).raw;
  }

  /** Arms the device's 30 s registration window for `privilege` and waits for the button. Returns the device key to pin. */
  async register(privilege: PrivilegeLevel): Promise<Uint8Array> {
    await this.invoke({ case: 'registerClient', value: create(RegisterRequestSchema, { privilege: privilegeToProto(privilege) }) }, 'ack', SecurePeripheral.registerTimeoutMs);
    return this.link.remoteStaticKey!;
  }

  async unregister(): Promise<void> {
    await this.invoke({ case: 'unregisterClient', value: create(UnregisterRequestSchema) }, 'ack');
  }

  async enroll(clientPublicKey: Uint8Array): Promise<void> {
    await this.invoke({ case: 'enroll', value: create(EnrollRequestSchema, { clientPublicKey }) }, 'ack');
  }

  /**
   * Sends one MCUmgr frame (an SMP header and its CBOR body) and returns the
   * frame MCUmgr on the device replies with. Needs a high privilege session.
   */
  async mcuMgr(frame: Uint8Array): Promise<Uint8Array> {
    if (frame.length > SecurePeripheral.maxMcuMgrFrame) {
      throw new RangeError(`An MCUmgr frame is at most ${SecurePeripheral.maxMcuMgrFrame} bytes.`);
    }
    const response = await this.invoke({ case: 'mcumgr', value: create(McuMgrRequestSchema, { frame }) }, 'mcumgr', SecurePeripheral.mcuMgrTimeoutMs);
    return response.result.case === 'mcumgr' ? new Uint8Array(response.result.value.frame) : new Uint8Array(0);
  }

  /**
   * Ends the session and releases the peripheral. When the peripheral is
   * connected and the handshake has run, `Close` is the last request of the
   * session, and the device disconnects after it has answered. A phone
   * reports that disconnection at once. After its own disconnect call,
   * Android keeps the radio link up for some seconds, and the device does not
   * advertise in that time.
   *
   * `BlePeripheral.close` then disconnects from this side if the device has
   * not done so within `closeTimeoutMs` or has refused the request. No `Close`
   * is sent while a command is in flight.
   */
  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    if (this.peripheral.isConnected && this.link.isEstablished && this.gate.tryAcquire()) {
      try {
        await this.requestClose();
      } finally {
        this.gate.release();
      }
    }
    this.link.close();
    await this.peripheral.close();
  }

  /**
   * Sends `Close` and waits for the device to disconnect. The wait ends early
   * when the device refuses the request or the request fails. The device can
   * disconnect before its response has reached the phone, and the request
   * then fails or stays unanswered, so the response and the disconnection are
   * awaited together.
   */
  private async requestClose(): Promise<void> {
    const id = ++this.nextId;
    const body = toBinary(RequestSchema, create(RequestSchema, { id, op: { case: 'close', value: create(CloseRequestSchema) } }));
    // The listener is added before the request is written, so the
    // disconnection is not missed.
    let stopListening = (): void => {};
    const disconnection = new Promise<void>((resolve) => {
      stopListening = this.peripheral.onStateChange((state) => {
        if (state === 'disconnected') resolve();
      });
    });
    // A request that is still unanswered when the wait ends fails when the
    // link is closed, and that failure is dropped here.
    const answered = this.receive(id, body).then(
      () => ({ failure: null }),
      (failure: unknown) => ({ failure: failure ?? new BleTransportError('The request failed.') })
    );
    const refused = answered.then(async ({ failure }) => {
      if (failure === null) {
        await disconnection;
        return true;
      }
      if (!this.peripheral.isConnected) return true;
      IoLog.debug(`Close failed (${failure instanceof Error ? failure.message : String(failure)}).`);
      return false;
    });
    let disconnected = false;
    try {
      disconnected = await withTimeout(Promise.race([disconnection.then(() => true), refused]), SecurePeripheral.closeTimeoutMs);
    } catch (e) {
      if (!(e instanceof DeadlineExceeded)) throw e;
    } finally {
      stopListening();
    }
    if (!disconnected) IoLog.debug('The device did not disconnect after Close. Disconnecting from this side.');
  }

  private async invoke(op: Request['op'], expected: ResultCase, timeoutMs?: number): Promise<Response> {
    const request = toBinary(RequestSchema, create(RequestSchema, { op }));
    const { response } = await this.exchange(request, timeoutMs ?? this.commandTimeoutMs);
    if (response.result.case !== expected) {
      throw new BleTransportError(`The response carried ${response.result.case ?? 'nothing'} where ${expected} was expected.`);
    }
    return response;
  }

  /**
   * Sends `request` with the next request id in front of it, and returns the
   * response with that id, decoded as a link response and as received. A
   * field that `link.proto` does not define is skipped by the decoder, so an
   * application's result does not stop it.
   */
  private exchange(request: Uint8Array, commandTimeoutMs: number): Promise<{ response: Response; raw: Uint8Array }> {
    if (this.closed) {
      throw new InvalidStateError('The peripheral has been closed.');
    }
    return this.gate.withLock(async () => {
      const id = ++this.nextId;
      const header = toBinary(RequestSchema, create(RequestSchema, { id }));
      const body = new Uint8Array(header.length + request.length);
      body.set(header);
      body.set(request, header.length);
      if (body.length > SecurePeripheral.maxEncodedRequest) {
        throw new InvalidStateError(
          `Encoded request is ${body.length} bytes; the maximum is ${SecurePeripheral.maxEncodedRequest} (type + AEAD tag must fit under ${SecurePeripheral.maxFrame}).`
        );
      }
      try {
        return await withTimeout(this.receive(id, body), commandTimeoutMs);
      } catch (e) {
        if (e instanceof DeadlineExceeded) {
          // The session is unusable after a timeout: a late reply would arrive
          // on the next command. Close the link so that nothing else reads it.
          this.link.close();
          throw new BleTimeoutError(`The command timed out after ${Math.round(commandTimeoutMs / 1000)}s.`);
        }
        throw e;
      }
    });
  }

  private async receive(id: number, body: Uint8Array): Promise<{ response: Response; raw: Uint8Array }> {
    await this.link.send(body);
    for (;;) {
      const raw = await this.link.receive();
      let response: Response;
      try {
        response = fromBinary(ResponseSchema, raw);
      } catch (e) {
        throw new BleTransportError('Undecodable frame; the stream is desynchronized.', e);
      }
      if (response.id !== id) {
        IoLog.debug(`Dropping stale response ${response.id} while awaiting ${id}.`);
        continue;
      }
      if (response.status !== Status.OK) {
        throw new CommandError(response.status, response.detail);
      }
      return { response, raw };
    }
  }
}
