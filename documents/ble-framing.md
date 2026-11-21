<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# GATT message framing

BlueConnect carries one buffer of any agreed length over ATT writes and
notifications and reassembles it on the other side. The MAUI
implementation is `clients/maui/StonyGrey/BlueConnect/Core/SegmentLink.cs`
and the firmware's is `firmware/common/src/segment.c`. Both deliver an
opaque buffer and do not interpret it.

One ATT write or notification carries at most `ATT_MTU − 3` bytes, 20 at
the default MTU. That is the only portable atomic unit on GATT, so
anything larger is split by this protocol.

A message is a `START` segment, zero or more continuations, and an `END`
segment. A message that fits in one segment sets both flags. Each
segment has a one-byte header. There is no length field, because the ATT
value length already gives the size of each segment.

The host sends with Write Request and the device sends with
Notification. A missing, extra, or oversized segment discards the
message it belongs to, and the `Read` or `Write` fails.

## Segment format

```
  7   6   5   4   3   2   1   0
+---+---+---+---+---+---+---+---+
|      seq      | 0 | A | E | S |
+---+---+---+---+---+---+---+---+
```

| Bits | Mask | Name | Meaning |
|---|---|---|---|
| 0 | `0x01` | `START` | First segment of a message. |
| 1 | `0x02` | `END` | Last segment of a message. |
| 2 | `0x04` | `ABORT` | Discard any partial message in this direction. Data is ignored. |
| 3 | `0x08` | reserved | Send 0. Reject if set. |
| 7–4 | `0xF0` | `seq` | The first segment's `seq` may be anything. Each following segment adds 1, mod 16. |

The header is followed by up to `ATT_MTU − 4` data bytes. An `ABORT` is
the header alone.

At the default MTU a segment carries 19 data bytes, so a 2 KiB message
is 108 segments. At the 182-byte payload iOS usually negotiates, it is
twelve.

`seq` wraps every 16 segments. The check is that each `seq` is the
previous one plus 1, so a loss of exactly 16 consecutive segments is not
detected as a gap. The incomplete-message timeout and the caller's own
checks cover that case.

## Worked example

A 32-byte message `M` at the default MTU, starting at `seq = 3`, is two
segments:

```
0x31  M[0] … M[18]      START, seq 3, 19 data bytes   (20-byte ATT value)
0x42  M[19] … M[31]     END,   seq 4, 13 data bytes   (14-byte ATT value)
```

If the second segment does not arrive, the receiver keeps the partial
message for 5 s and then sends `ABORT`.

## Sender

Let `cap = ATT_MTU − 4`, the data bytes per segment.

1. If the message is longer than the peer's cap, fail without sending.
2. Choose a starting `seq`.
3. Send the first segment with `START`, and with `END` if the message
   fits.
4. While bytes remain, add 1 to `seq` and send a continuation. Set `END`
   on the last.

The central writes with a Write Request and waits for each
acknowledgement. The peripheral notifies and does not wait.

If a send fails or is cancelled, the sender emits one `ABORT` and fails
the `Write`. The host gives that abort 2 s.

Two messages are never interleaved in one direction. The two directions
are independent.

## Receiver

For each direction the receiver keeps the expected `seq` and the partial
message.

```
                    ┌─────────────┐
                    │    idle     │
                    └──────┬──────┘
                           │ START
                           ▼
                    ┌─────────────┐
           more     │ assembling  │  END
         ◄──────────┤             ├──────────► deliver, idle
           seq +1   └──────┬──────┘
                           │ gap / bad bits / overflow / orphan
                           ▼
                    ┌─────────────┐
                    │ send ABORT  │──────────► idle, fail Read
                    └─────────────┘
```

1. Empty value or reserved bit set: send `ABORT` and fail.
2. `ABORT`: discard the partial message. A `Read` in progress fails.
3. `START`: discard any partial message, record `seq`, and append the
   data.
4. Continuation while idle: send `ABORT` and fail.
5. Continuation with the wrong `seq`: send `ABORT` and fail.
6. Message longer than the local cap: send `ABORT` and fail.
7. `END`: deliver the message.
8. No segment for 5 s while assembling: send `ABORT` and fail.

A failed `Read` or `Write` is reported to the caller. This layer does
not decide whether to close the connection.

## Cap

Each side stops accumulating at a local cap. The host and the firmware
both use 2304 bytes (`VerdigrisPeripheral.MaxFrame`, `SEG_MAX_MESSAGE`).
The peers do not negotiate it, so the two constants must be kept equal.

## Connection lifecycle

| Event | Action |
|---|---|
| Connect | Idle in both directions. |
| Disconnect | Discard the partial message and fail any `Read` or `Write` in progress. |
| MTU update | Use the new size for the segments that follow. |

There is no version field. An incompatible change to the header would be
a new characteristic UUID.

## What this layer does not do

It does not make delivery reliable. A dropped notification fails one
message cleanly, and the messages after it are unaffected.

It carries no type byte, channel, transaction id, or checksum. Those
belong to the buffer the caller supplies.

It is not L2CAP CoC. Callers write a buffer and read a buffer, so CoC
could replace this layer without changing them once every target OS
exposes it.
