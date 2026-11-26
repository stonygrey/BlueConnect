<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# Connection Security

This document describes how a Zaffre app and a device running the
firmware (`firmware/noise/`) set up an encrypted, mutually authenticated
link over BLE.

Each side has a long-term X25519 key pair, its identity. Pairing is
mutual key pinning. Both sides run a
[Noise XX](https://noiseprotocol.org/noise.html) handshake, which proves
possession of those keys, and after a button press on the device each
stores the other's public key. Every later session runs a new handshake
with new ephemeral keys, which gives forward secrecy. A client that
holds a pin opens with Noise IK, which takes two messages where XX takes
three. All traffic is sealed with AES-256-GCM.

The device accepts a new ceremony at any time from any client, and the
button press authorizes it. Physical possession is the device's root of
trust.

The suites are `Noise_XX_25519_AESGCM_SHA256` and
`Noise_IK_25519_AESGCM_SHA256`, both with the prologue
`BlueConnectLink/1`.

## Layer stack

Security is one layer, below the protobuf commands and above the GATT
transport. Every application frame is sealed, paired or not.

```mermaid
flowchart TB
    subgraph app["Zaffre app (initiator)"]
        A1["Verdigris commands<br/>(protobuf request / response)"]
        A2["SecureLink<br/>(Noise XX/IK + AES-GCM)"]
        A3["SegmentLink<br/>one-byte header + data"]
        A4["Platform BLE backend"]
    end
    subgraph dev["Verdigris device (responder)"]
        D1["Command dispatcher<br/>(nanopb request / response)"]
        D2["link.c<br/>(Noise XX/IK + AES-GCM via PSA)"]
        D3["Segment reassembly<br/>one-byte header + data"]
        D4["Verdigris GATT service<br/>RX write / TX notify"]
    end
    A1 --> A2 --> A3 --> A4
    A4 -. "BLE radio" .- D4
    D4 --> D3 --> D2 --> D1
```

## Wire framing

Messages are segmented over GATT ([ble-framing.md](ble-framing.md)).
After reassembly, the first byte is a type: `0x01` is a handshake
message and `0x02` is a sealed frame. Any other value is dropped.

## Identities

| Party | Key | Generated | Stored |
|---|---|---|---|
| App | X25519 static pair, one per tier | first launch | the platform's secure store |
| Device | X25519 static pair | first secure use, from the SoC's TRNG | settings flash (`vg/sk`) |

The public key is the identity. After pairing, each side also stores the
peer's public key as a pin.

### Privilege tiers

The device has two pin slots, low and high, with one client per slot.
The `Pair` request names the tier, and the matching button confirms it:
Button 2 for low, Button 3 for high. At session time the device looks up
the slot that holds the key the handshake proved.

Each command has a minimum tier:

| Tier | Commands |
|---|---|
| none | `Pair` |
| low | Echo, read LED, read time, sqrt, fib, `Unpair` |
| high | read and set the serial number, set LED, set time, `McuMgr` |

A key in no slot gets `STATUS_UNAUTHENTICATED` for everything except
`Pair`. A command above the session's tier gets
`STATUS_PERMISSION_DENIED`.

`Unpair` clears the caller's own slot. Holding Button 3 for 5 s, or
`vg clear`, clears both slots. Holding Buttons 2 and 3 together for 5 s,
or `vg wipe`, also replaces the device identity.

## Pairing lifecycle

```mermaid
stateDiagram-v2
    direction LR
    Unpaired: Unpaired: encrypted sessions,<br/>any handshake accepted,<br/>Pair is the only command served
    Window: Pairing window, 30 s<br/>LED2+BTN2 low · LED3+BTN3 high
    Paired: Paired: encrypted sessions,<br/>commands require the pinned key

    [*] --> Unpaired
    Unpaired --> Window: app sends Pair
    Paired --> Window: another client sends Pair
    Window --> Paired: matching button<br/>(occupant replaced if a new key)
    Window --> Unpaired: timeout or privilege mismatch,<br/>pin unchanged
    Paired --> Unpaired: Unpair command,<br/>BUTTON3 held 5 s,<br/>or vg clear on serial
```

## Recognizing a paired device

The link has no Bluetooth bond. A bond carries the Identity Resolving
Key (IRK) that lets a phone's Bluetooth stack resolve a private address.
Without one, the stack reports the device as new after every address
change, so the application recognizes the device from its advertisement.

### Private address without a bond

`CONFIG_BT_PRIVACY` makes Zephyr advertise from a resolvable private
address and replace it every `CONFIG_BT_RPA_TIMEOUT` seconds (900 by
default). The firmware refuses every SMP pairing request, so no stack
ever receives the IRK.

The firmware also replaces the address whenever the advertisement
changes: when pairing mode starts or ends, when a slot changes, and when
the serial number is set. An observer cannot link the state before the
change to the state after.

The timed replacement applies only while the device is anonymous. While
it advertises its serial number, the serial number already identifies
it, so the address stays.

### Identity tokens

The advertisement has one layout in every state:

```
Advertisement (25 of 31 bytes)
 02 01 06                      flags
 15 FF                         manufacturer data, 21 bytes follow
    FF FF                      company id (test value)
    ss                         status byte (bit 0 low pinned, bit 1 high pinned)
    01                         format version
    n0 n1 n2 n3 t0 t1 t2 t3    low slot token:  nonce, tag
    n0 n1 n2 n3 t0 t1 t2 t3    high slot token: nonce, tag

Scan response (18 bytes, or 24 in pairing mode)
 11 07 <16-byte service UUID>  Verdigris service
 05 09 'N' 'N' 'N' 'N'         local name: the serial number, in pairing mode only
```

Each pinned slot has a token key:

```
K = HKDF-SHA256(X25519(own static private, peer static public))
    no salt, info "BlueConnectAdv/1"
```

The device and the client each compute `K` from their own private key
and the other's pinned public key, so pairing needs no further exchange.
The device's public key alone is not enough to compute it.

A token is a random 4-byte nonce followed by the first 4 bytes of
`HMAC-SHA256(K, nonce)`. An empty slot carries 8 random bytes. The
firmware draws new tokens with every new address, because a token that
outlived its address would link the two.

A match does not authenticate the device. A recorded advertisement can
be replayed, and a random tag matches about once in 4 billion. In either
case the client opens Noise IK to an impostor that cannot complete it.

The status byte is an unauthenticated hint for the scan list.
Enforcement never depends on it.

### A stable id in the scanner

With a bond, the stack resolves the private address and reports the
device under an address that never changes. The client's scanner does
the same job with the tokens. The application gives the scanner the
token key of each pairing, and the scanner checks every advertisement
against them.

A recognized device is listed under a device id: the first 8 bytes of
the SHA-256 of its public key, in hex. It keeps that id and one entry in
the scan cache at every address. Any other device is listed under the id
the platform reports, which changes with the address.

| | Bond | Tokens |
|---|---|---|
| What resolves the address | The IRK, in the controller or the OS | The token key, in the scanner |
| Stable id | The identity address | An id derived from the device's public key |
| A device the client is not paired with | Shows its changing address | The same |
| When the new address is resolved | On any packet from it | On the first advertisement from it |

Two limits follow from doing this above the stack:

- A connect that starts just after an address change, before the
  scanner has heard the new address, goes to the old address and fails.
  The retry succeeds.
- A replayed advertisement moves the device's entry to the replayer's
  address until the device is next heard. A connect in that time fails
  the pin check.

### Pairing mode

The serial number would identify the device to anyone, so it is
advertised only in pairing mode. A device with no slot pinned is always
in pairing mode. Otherwise a short press of Button 2 or 3, or
`vg pairmode`, starts it for 60 s, and a completed pairing or enrollment
ends it.

The GAP Device Name can be read without a handshake, so it is the
constant `Verdigris`.

## Handshake

The handshake runs at the start of every session. `e` is a fresh
ephemeral key pair and `s` is a static key pair.

```mermaid
sequenceDiagram
    participant A as App (initiator)
    participant D as Device (responder)

    Note over A,D: both initialize with protocol name + prologue "BlueConnectLink/1"

    A->>D: msg 1: e (app ephemeral public key, 32 B)

    Note over D: mixes DH(e_dev, e_app) → encryption starts
    D->>A: msg 2: e, then s encrypted, then an empty payload sealed
    Note over A: decrypts device static key s<br/>mixes DH(e_app, e_dev) and DH(e_app, s_dev)
    Note over A: PIN CHECK: if paired, s_dev must equal the pinned key

    A->>D: msg 3: s encrypted, then an empty payload or endorsement sealed
    Note over D: decrypts app static key s<br/>mixes DH(e_dev, s_app)

    Note over A,D: Split: two independent AES-256-GCM keys,<br/>one per direction, nonce counters start at 0
```

1. **msg 1 (`e`)**: the app sends a fresh ephemeral key. This is the
   only plaintext message.
2. **msg 2 (`e, ee, s, es`)**: the device answers with its own
   ephemeral. Encryption starts here, so the device's static key is sent
   encrypted and a passive observer does not learn it. Only the holder
   of the device's static private key can complete the handshake.
3. **msg 3 (`s, se`)**: the app sends its static key encrypted and
   proves possession of it.
4. **Split**: the key material is expanded into two one-way session
   keys. They are unique to the session, and a static key stolen later
   does not decrypt recorded traffic.

The handshake payloads are empty, so messages 2 and 3 end with the
16-byte tag of an empty payload. A .NET client must pass that payload as
an empty array: .NET on Android aborts the process when AES-GCM is given
an empty input with a null pointer.

### The abbreviated handshake (IK)

A client that already holds the device's key opens with IK. Message 1
(96 bytes) carries its ephemeral and its static key encrypted to the
device's key, and the device's reply (48 bytes) completes the session.
This saves a round trip on every command.

The device tells the patterns apart by the length of the first frame: 32
bytes is XX and 96 is IK. A stale pin, after the device was wiped, fails
the first decrypt on the device, which then sends nothing. The app times
out.

IK does not hide the device from an active prober. Anyone can still run
XX, which returns the device's static key.

## Client endorsement (optional)

An endorsement is a CA's signature over a client's public key. It does
not replace pairing and it grants no privilege. It only marks the
session as endorsed.

The client sends it as the payload of XX message 3. The device never
sends one.

| Device root | App payload | Result |
|---|---|---|
| none | empty | handshake completes |
| none | endorsement | handshake completes, endorsement ignored |
| loaded | empty | handshake completes, session not endorsed |
| loaded | valid endorsement of the proven key | session endorsed |
| loaded | endorsement that fails the signature or names another key | handshake aborted |

The blob is 97 bytes, small enough for a handshake payload:

```
offset  size  field
     0     1  version (0x01)
     1    32  subject: initiator X25519 public key
    33    64  Ed25519 signature over version || subject
```

The CA private key is only on the tool host (`lib/noise-ca.key`,
gitignored). The root public key is written to the device over USB.

```bash
lib/device noise-ca-gen                  # once
lib/device noise-ca-root                 # write the root to the device
lib/device noise-ca-sign <hex32> --out noise-high.cert
```

[clients.md](clients.md#storage-and-endorsement) says where each app
reads the file from.

## Pairing ceremony

Pairing runs over a completed handshake. The channel is encrypted and
both keys are proven, but neither is pinned. The button press pins them.

```mermaid
sequenceDiagram
    actor U as Operator
    participant A as App
    participant D as Device

    A->>D: connect + Noise XX handshake
    Note over A,D: keys exchanged and proven, neither pinned yet
    A->>D: Pair command (sealed)
    D->>D: arm 30 s window, blink matching LED
    U->>D: press matching button (2=low, 3=high)
    D->>D: pin the session's app key (settings flash)
    D->>A: Ack (sealed)
    A->>A: pin the device key (secure storage)
    Note over A,D: paired: every future session enforces the pins
```

If the button is not pressed, or the wrong one is, the device answers
`STATUS_UNAUTHENTICATED` and nothing is stored on either side. If the
slot held another client, the press replaces it.

The press may also come first. A short press starts pairing mode, and a
`Pair` request for that tier that arrives within the 60 s is confirmed
at once.

The app waits 40 s for the `Pair` answer, which is longer than the
device's 30 s window.

### USB provisioning

`lib/device noise-provision <low|high>` generates an app identity on the
host, pins its public key into the slot over USB, and prints a QR for
the app to scan. The QR carries the private key, so the label is the
credential. A slot provisioned this way is locked: the ceremony does not
replace it and `Unpair` does not clear it. Only `vg clear` and the
button hold do.

### Enrollment

Enrollment puts a phone's own key into the low slot with nothing pressed
on the device. The device holds a third key, the enrollment key, written
over USB by `lib/device noise-provision enroll`. Its QR is the kit card.

A phone that scans the card opens a session as the enrollment key and
sends `Enroll` with its own low-tier public key. The device pins that
key. The phone does not store the enrollment key.

A session opened with the enrollment key is served `Enroll` and nothing
else, so the card grants no access by itself. One enrolled phone is
pinned at a time, and a second phone that scans the card replaces the
first. The button ceremony is refused for an enrolled slot.

## Transport

After the handshake, every application message is one sealed frame. The
cipher is AES-256-GCM with a 16-byte tag. The nonce is a 64-bit counter
that starts at 0 and increments per message. Each direction has its own
key and counter.

A changed, replayed, or reordered frame fails to decrypt, and the
session ends. GATT delivers in order, which is what allows the strict
counter.

Sessions are per connection. A handshake message 1 on an established
session replaces it, which is how one connection carries several
sessions.

## Firmware update

The firmware is updated with Zephyr's MCUmgr and the MCUboot bootloader.
MCUmgr's Bluetooth, UART, and shell transports are not built. Its only
transport is `firmware/common/src/dfu.c`, which takes each MCUmgr frame
from a `McuMgr` command and returns MCUmgr's reply as that command's
response. `McuMgr` needs the high tier, so an update is sent, started,
and confirmed only on a high privilege Noise session, and the image is
encrypted in transit like any other command.

MCUmgr serves two command groups: image (list, upload, test, confirm)
and OS (echo, reset, parameters, bootloader information).

Four checks apply to an image, and none of them depends on the client:

1. `dfu.c` refuses an upload at its first chunk when the image's version
   is not higher than the running image's.
2. MCUboot starts an image only if its Ed25519 signature verifies. On
   the nRF54L15 the public key is in the Key Management Unit, where
   MCUboot can use it and no code can read it. The nRF52840 has no such
   unit, so its MCUboot image contains the key.
3. MCUboot installs an image only if its version is higher than the
   installed one.
4. A new image starts on trial. MCUboot exchanges the slots back at the
   next reset unless the image is confirmed. A client confirms it with
   an MCUmgr command on a session opened with the new firmware, which
   shows that the new firmware still accepts the pairing. If no confirm
   arrives within 5 minutes, the device resets itself.

The image is signed and not encrypted at rest, because the firmware
source is public.

On the clients, the Kotlin, Swift, Flutter, and React Native apps run
Nordic's MCUmgr libraries with a transport that sends each frame through
the Noise session. The MAUI app uses `StonyGrey.McuMgr`, because
Nordic has no library for Windows.

## Attacker outcomes

| Attacker | Outcome |
|---|---|
| Passive sniffer | Ciphertext only. Static keys are encrypted in the handshake, and a key that leaks later does not decrypt past sessions. |
| Impersonating the device to a paired app | Rejected at the message 2 pin check. |
| Impersonating the app to a paired device | The handshake completes, but every command except `Pair` gets `STATUS_UNAUTHENTICATED`. |
| Tampering with or replaying sealed frames | The frame fails to decrypt. |
| High-privilege command from a low-privilege pairing | `STATUS_PERMISSION_DENIED`. |
| Radio-only attacker trying to take a slot | Nothing. Without the button press the pin is unchanged. |
| Active MITM during a pairing window | The press pins whichever client sent `Pair`. Run the ceremony in a controlled setting. |
| Attacker with physical possession | Out of scope. Possession is the root of trust. A takeover is visible to the displaced client, whose next session fails. |
| Sending a firmware image without a high-privilege pairing | `STATUS_PERMISSION_DENIED`, or `STATUS_UNAUTHENTICATED` with no pairing. No DFU service is exposed outside the session. |
| A high-privilege client sending an unsigned or older image | MCUboot does not install it, and the running image is unchanged. |
| Forged advertisement status | No effect. Enforcement ignores the advertisement. |
| Passive observer tracking a paired device | The address and the tokens change together, and the serial number is not advertised. |
| Replayed advertisement | The paired client connects and opens IK, which the impostor cannot answer. |
| Active prober tracking a device | Anyone can run XX and read the device's static key. Preventing this would mean restricting the handshake to pairing mode. |

## Code

| Piece | MAUI client | Firmware |
|---|---|---|
| Noise | `Secure/Links.cs` over [Torann](https://github.com/stonygrey/torann) | `firmware/noise/src/link.c` |
| Framing | `Core/SegmentLink.cs` | `firmware/common/src/segment.c` |
| Identity tokens | `Secure/AdvertisingIdentity.cs`, `Core/ScannerBase.cs` | `link_adv_tokens` in `link.c`, advertising in `firmware/common/src/app_main.c` |
| Storage | `Zaffre/Services/NoiseCredentialService.cs` | settings flash (`vg/sk`, `vg/pin_lo`, `vg/pin_hi`) |
| Endorsement | `Secure/ClientEndorsement.cs` | Ed25519 verify in `link.c` |
| Crypto primitives | .NET AES-GCM, SHA-256, HMAC; BouncyCastle X25519, Ed25519 | PSA Crypto |

The other four clients have the same pieces under the same names
([clients.md](clients.md)).

Noise XX is [formally verified](https://noiseexplorer.com). Torann is
validated against the cacophony test vectors. The firmware's responder
in `link.c` is hand-written C.
