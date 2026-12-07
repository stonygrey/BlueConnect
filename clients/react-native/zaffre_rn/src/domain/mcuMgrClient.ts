// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { McuMgrLink } from '@stonygrey/blueconnect-dfu';
import { Encoder } from 'cbor-x';

/**
 * The device answered an MCUmgr request with an error. `group` is null for one
 * of MCUmgr's general codes, and otherwise the number of the group whose own
 * code `code` is.
 */
export class McuMgrError extends Error {
  constructor(
    readonly code: number,
    readonly group: number | null = null
  ) {
    super(group === null ? `MCUmgr error ${code}` : `MCUmgr group ${group} error ${code}`);
    this.name = 'McuMgrError';
  }
}

/** The map in an MCUmgr request or reply. */
export type McuMgrMap = Record<string, unknown>;

const read = 0;
const write = 2;
const version = 1;
const headerLength = 8;

/**
 * A map is written with the shortest length that holds it, and bytes are
 * written as a CBOR byte string with no tag, which is what Zephyr's decoder
 * reads.
 */
const cbor = new Encoder({ useRecords: false, variableMapSize: true, tagUint8Array: false });

/**
 * Sends MCUmgr requests through a link and returns the replies. A request is
 * an 8-byte SMP header and a CBOR map, and so is its reply.
 *
 * The header carries SMP version 2, so a group's own error comes back in an
 * `err` map with the group's number. A general error comes back in `rc`.
 */
export class McuMgrClient {
  private sequence = 0;

  constructor(private readonly link: McuMgrLink) {}

  /** Sends a read request for `command` of `group` and returns the reply's map. */
  read(group: number, command: number, body: McuMgrMap = {}): Promise<McuMgrMap> {
    return this.request(read, group, command, body);
  }

  /** Sends a write request for `command` of `group` and returns the reply's map. */
  write(group: number, command: number, body: McuMgrMap = {}): Promise<McuMgrMap> {
    return this.request(write, group, command, body);
  }

  private async request(operation: number, group: number, command: number, body: McuMgrMap): Promise<McuMgrMap> {
    const payload = cbor.encode(body);
    const sequence = this.sequence;
    this.sequence = (this.sequence + 1) & 0xff;
    const frame = new Uint8Array(headerLength + payload.length);
    const header = new DataView(frame.buffer);
    header.setUint8(0, (version << 3) | operation);
    header.setUint16(2, payload.length);
    header.setUint16(4, group);
    header.setUint8(6, sequence);
    header.setUint8(7, command);
    frame.set(payload, headerLength);

    const reply = await this.link.exchange(frame);
    if (reply.length < headerLength) throw new Error('The device returned a frame shorter than an MCUmgr header.');
    const replyHeader = new DataView(reply.buffer, reply.byteOffset, reply.byteLength);
    const length = replyHeader.getUint16(2);
    // A reply's operation is its request's plus one.
    if ((reply[0] & 7) !== operation + 1 || replyHeader.getUint16(4) !== group || reply[6] !== sequence || reply[7] !== command) {
      throw new Error('The device returned a reply to a different MCUmgr request.');
    }
    if (reply.length < headerLength + length) throw new Error('The device returned an MCUmgr frame that is cut short.');
    let decoded: unknown;
    try {
      decoded = cbor.decode(reply.subarray(headerLength, headerLength + length));
    } catch {
      throw new Error('The device returned an MCUmgr reply that is not CBOR.');
    }
    if (!isMap(decoded)) throw new Error('The device returned an MCUmgr reply that is not a map.');
    const error = decoded.err;
    if (isMap(error)) throw new McuMgrError(Number(error.rc ?? 0), typeof error.group === 'number' ? error.group : null);
    const code = decoded.rc;
    if (typeof code === 'number' && code !== 0) throw new McuMgrError(code);
    return decoded;
  }
}

export function isMap(value: unknown): value is McuMgrMap {
  return typeof value === 'object' && value !== null && !Array.isArray(value) && !(value instanceof Uint8Array);
}
