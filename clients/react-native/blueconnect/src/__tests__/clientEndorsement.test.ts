// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { IoLog } from '../core/ioLog';
import { SegmentLink } from '../core/segmentLink';
import { ClientEndorsement } from '../secure/clientEndorsement';
import { FrameType } from '../secure/frameType';
import { LinkIdentity, LinkSecurity } from '../secure/linkProtocol';
import { SecureLink } from '../secure/secureLink';
import { VerdigrisPeripheral } from '../verdigris/verdigrisPeripheral';
import { NoiseProtocol } from './fakeTorann';
import { LoopbackPipe } from './pipes';

jest.mock('@stonygrey/torann', () => jest.requireActual('./fakeTorann'));

beforeAll(() => {
  IoLog.sink = () => {};
});

function endorsement(publicKey: Uint8Array): Uint8Array {
  return Uint8Array.of(ClientEndorsement.version, ...publicKey, ...new Uint8Array(ClientEndorsement.signatureLength).fill(0xa5));
}

/** Runs the responder half of one handshake and returns what the initiator sent after message 1. */
async function handshake(security: LinkSecurity): Promise<{ lengths: number[]; payload3: Uint8Array | null }> {
  const [a, b] = LoopbackPipe.pair(20);
  const segments = new SegmentLink(b, VerdigrisPeripheral.maxFrame);
  const pinned = security.pinnedPeerKey !== null;
  const xx = NoiseProtocol.parse('Noise_XX_25519_AESGCM_SHA256');
  const responder = NoiseProtocol.parse(pinned ? 'Noise_IK_25519_AESGCM_SHA256' : 'Noise_XX_25519_AESGCM_SHA256').createHandshake({
    initiator: false,
    localStatic: xx.generateKeyPair(),
  });
  const lengths: number[] = [];
  let payload3: Uint8Array | null = null;
  const run = (async () => {
    const [, message1] = FrameType.split(await segments.read());
    lengths.push(message1.length);
    responder.readMessage(message1);
    const reply = responder.writeMessage();
    lengths.push(reply.message.length);
    await segments.write(FrameType.bundle(FrameType.handshake, reply.message));
    if (!pinned) {
      const [, message3] = FrameType.split(await segments.read());
      lengths.push(message3.length);
      payload3 = responder.readMessage(message3).payload;
    }
  })();
  const link = new SecureLink(a, VerdigrisPeripheral.maxFrame, security);
  await link.establish();
  await run;
  await link.close();
  return { lengths, payload3 };
}

test('a blob is 97 bytes and starts with the version byte', () => {
  const blob = endorsement(LinkIdentity.generate().publicKey);
  expect(blob.length).toBe(97);
  expect(ClientEndorsement.isBlob(blob)).toBe(true);
  expect(ClientEndorsement.isBlob(new Uint8Array(40))).toBe(false);
  expect(ClientEndorsement.isBlob(new Uint8Array(97))).toBe(false);
});

test('an endorsement for another key is not one for this key', () => {
  const identity = LinkIdentity.generate();
  const blob = endorsement(identity.publicKey);
  expect(ClientEndorsement.isBlobFor(blob, identity.publicKey)).toBe(true);
  expect(ClientEndorsement.isBlobFor(blob, LinkIdentity.generate().publicKey)).toBe(false);
});

test('an endorsement is sent in XX message 3, which is then 161 bytes', async () => {
  const identity = LinkIdentity.generate();
  const blob = endorsement(identity.publicKey);
  const seen = await handshake(new LinkSecurity(identity, null, blob));
  expect(seen.payload3).toEqual(blob);
  expect(seen.lengths).toEqual([32, 96, SecureLink.handshakeMessage3EndorsedLength]);
  expect(SecureLink.handshakeMessage3EndorsedLength).toBe(161);
});

test('a malformed endorsement is not sent', async () => {
  const seen = await handshake(new LinkSecurity(LinkIdentity.generate(), null, new Uint8Array(40)));
  expect(seen.payload3).toEqual(SecureLink.handshakePayload);
  expect(seen.lengths).toEqual([32, 96, 64]);
});

test('a pinned initiator does not send its endorsement', async () => {
  const identity = LinkIdentity.generate();
  const pin = Uint8Array.from({ length: 32 }, (_, i) => i + 1);
  const seen = await handshake(new LinkSecurity(identity, pin, endorsement(identity.publicKey)));
  expect(seen.lengths).toEqual([96, 48]);
  expect(seen.payload3).toBeNull();
});
