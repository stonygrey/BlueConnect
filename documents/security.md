<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# Connection Security

This document describes how the [Noise Protocol Framework](https://noiseprotocol.org/noise.html) is combined with a registration ceremony
to secure and mutually authenticate the BLE link between a mobile/ desktop application and a peripheral.

Each side has a long-term X25519 key pair, its identity. A registration
is a client's public key stored in one of the device's two privilege
slots, and the client stores the device's public key with it. `Register`
creates a registration after a button press on the device, `Enroll`
creates one with the device's enrollment key, and `Unregister` clears the
caller's own. Both sides run a Noise XX handshake, which proves
possession of those keys, before either key is stored. Every later session runs a new handshake
with new ephemeral keys, which gives forward secrecy. Once registered, a client
opens with Noise IK, which takes two messages where XX takes three.
All traffic is sealed with AES-256-GCM.

The device accepts a new ceremony at any time from any client, and the
button press authorizes it. Physical possession is the device's root of
trust, and a button press demonstrates it.

The suites are `Noise_XX_25519_AESGCM_SHA256` and
`Noise_IK_25519_AESGCM_SHA256`, both with the prologue
`BlueConnectLink/1`.

## Layer stack

Security is one layer, below the protobuf commands and above the GATT
transport. Every application frame is sealed, registered or not.

```mermaid
flowchart TB
    subgraph app["Zaffre app (initiator)"]
        A1["Application commands<br/>(protobuf request / response)"]
        A2["SecureLink<br/>(Noise XX/IK + AES-GCM)"]
        A3["SegmentLink<br/>one-byte header + data"]
        A4["Platform BLE backend"]
    end
    subgraph dev["Device (responder)"]
        D1["Command dispatcher<br/>(nanopb request / response)"]
        D2["link.c<br/>(Noise XX/IK + AES-GCM via PSA)"]
        D3["Segment reassembly<br/>one-byte header + data"]
        D4["BlueConnect GATT service<br/>RX write / TX notify"]
    end
    A1 --> A2 --> A3 --> A4
    A4 -. "BLE radio" .- D4
    D4 --> D3 --> D2 --> D1
```

## Wire framing

Frames are segmented over GATT ([ble-framing.md](ble-framing.md)).
The first byte of a frame is its type: `0x01` is a handshake message
and `0x02` is a sealed frame. Any other value is dropped.

## Identities

| Party | Key | Generated | Stored |
|---|---|---|---|
| App | X25519 static pair, one per tier | first launch | the platform's secure store |
| Device | X25519 static pair | first secure use, from the SoC's TRNG | settings flash (`bc/sk`) |

The public key is the identity. After registration, each side also stores the
peer's public key as a pin.

### Privilege tiers

The device has two slots, each representing a privilege level, low and high, with one client per slot.
The `Register` request names the tier, and the matching button confirms it:
the first button for low, the second button for high. At session time the device looks up
the slot that holds the key the handshake proved.

Each command has a minimum tier:

| Tier | Commands |
|---|---|
| none | `Register`, `Close` |
| low | `Unregister` & low privilege commands, e.g. read the temperature |
| high | `McuMgr` & high privilege commands, e.g. read and set the advertising interval |

A client that is not registered gets `STATUS_UNAUTHENTICATED` for every command except
`Register` and `Close`. A command above the session's tier gets `STATUS_PERMISSION_DENIED`.

`Unregister` clears the caller's own slot. Holding the second button for
5 s, or `bc clear`, clears both slots. Holding the first and second
buttons together for 5 s, or `bc wipe`, also replaces the device
identity.

## Registration lifecycle

```mermaid
stateDiagram-v2
    direction LR
    Unregistered: Unregistered: encrypted sessions,<br/>any handshake accepted,<br/>Register and Close are the only commands served
    Window: Registration window, 30 s<br/>first button low · second button high
    Registered: Registered: encrypted sessions,<br/>commands require the pinned key

    [*] --> Unregistered
    Unregistered --> Window: app sends Register
    Registered --> Window: another client sends Register
    Window --> Registered: matching button<br/>(occupant replaced if a new key)
    Window --> Unregistered: timeout or privilege mismatch,<br/>pin unchanged
    Registered --> Unregistered: Unregister command,<br/>second button held 5 s,<br/>or bc clear on serial
```

## Recognizing a registered device

There are scenarios where it may not be desirable to advertise data that
could be used to uniquely identify a BLE peripheral. That same data (e.g.
a serial number) can be used by malicious actors to track the device.

It's for this same reason that the resolvable private address ([RPA](https://www.bluetooth.com/blog/enhancing-device-privacy-and-energy-efficiency-with-bluetooth-randomized-rpa-updates/)) is in widespread use.
A peripheral that uses one replaces its address at intervals.

A central resolves an RPA with the peripheral's Identity Resolving Key
(IRK), which it receives when the two devices bond.

Bonds however have their own usability issues, especially in scenarios where
a central may have a large number of them. The problem is exacerbated
when the bonded peripheral has no identifying information.

Without a bond, the stack reports the device as new after every address
rotation.

### Private address without a bond

`CONFIG_BT_PRIVACY` makes Zephyr advertise from a resolvable private
address and replace it every `CONFIG_BT_RPA_TIMEOUT` seconds. The
firmware refuses every SMP pairing request, so no stack ever receives
the IRK.

The firmware also replaces the address whenever the advertisement
changes: when registration mode starts or ends, when a slot changes, and when
the serial number is set. An observer cannot link the state before the
change to the state after.

A client that has not yet registered cannot tell one device from another by
its advertisement. To mitigate this issue, the firmware takes two steps
while in registration mode:

1. It includes the device's serial number in the advertisement.
2. It stops the timed address rotation, because a new address would list
   the device twice in a scanner.

Both steps end with registration mode.

So how does a central recognize a registered peripheral?

### Identity tokens

A central recognizes a registered peripheral by a token in its
advertisement. Only the device and the registered client can compute the
token, because it is made with a key that both derive from the registration. The
client checks the token of every advertisement it receives against that
key, and a match identifies the peripheral at any address. The token
does for the registered client what the IRK does for a bonded central. To
every other observer it is 8 random bytes that change with the address,
so it cannot be used to track the device.

That key is the token key, and each pinned slot has one:

```
K = HKDF-SHA256(X25519(own static private, peer static public))
    no salt, info "BlueConnectAdv/1"
```

The device and the client each compute `K` from their own private key
and the other's pinned public key, so registration needs no further exchange.
The device's public key alone is not enough to compute it.

A token is a random 4-byte nonce followed by a 4-byte tag, the first 4
bytes of `HMAC-SHA256(K, nonce)`. The client computes the tag from the
advertised nonce with its own `K` and compares it with the advertised
tag. An empty slot carries 8 random bytes. The firmware draws new tokens
with every new address, because a token that outlived its address would
link the two.

The advertisement has one layout in every state:

```
Advertisement (25 of 31 bytes)
 02 01 06                      flags
 15 FF                         manufacturer data, 21 bytes follow
    FF FF                      company id (test value)
    ss                         status byte: bit 0 low pinned, bit 1 high pinned,
                               bits 7 to 5 model code, bits 4 to 2 sent as 0
    01                         format version
    n0 n1 n2 n3 t0 t1 t2 t3    low slot token:  nonce, tag
    n0 n1 n2 n3 t0 t1 t2 t3    high slot token: nonce, tag

Scan response (18 bytes, or 24 in registration mode)
 11 07 <16-byte service UUID>  BlueConnect service
 05 09 'N' 'N' 'N' 'N'         local name: the serial number, in registration mode only
```

A match does not authenticate the device. A recorded advertisement can
be replayed, and a random tag matches about once in 4 billion. In either
case the client opens Noise IK to an impostor that cannot complete it.

The status byte is an unauthenticated hint for the scan list.
Enforcement never depends on it.

The model code is `CONFIG_BLUECONNECT_MODEL`, which each file under
`firmware/noise/boards/` sets, and an app shows the kit's name from it.
Every unit of a model sends the same code, so the code does not identify
a unit. It does tell kits of different models apart across address
changes. A product that should send nothing sets the code to 0.

### A stable id in the scanner

The application gives the scanner the token key of each registration, and
the scanner checks every advertisement against them.

A recognized device is listed under a device id: the first 8 bytes of
the SHA-256 of its public key, in hex. It keeps that id and one entry in
the scan cache at every address. Any other device is listed under the id
the platform reports, which changes with the address.

| | Bond | Tokens |
|---|---|---|
| What resolves the address | The IRK, in the controller or the OS | The token key, in the scanner |
| Stable id | The identity address | An id derived from the device's public key |
| When the new address is resolved | On any packet from it | On the first advertisement from it |

Two limits follow from doing this above the stack:

- A connect that starts just after an address change, before the
  scanner has heard the new address, goes to the old address and fails.
  The retry succeeds.
- A replayed advertisement moves the device's entry to the replayer's
  address until the device is next heard. A connect in that time fails
  the pin check.

### Registration mode

The serial number would identify the device to anyone, so it is
advertised only in registration mode. A device with no slot pinned is always
in registration mode. Otherwise a short press of the first or second button, or
`bc registermode`, starts it for 60 s, and a completed registration or enrollment
ends it.

The GAP Device Name can be read without a handshake, so it is the
constant `CONFIG_BT_DEVICE_NAME` of `firmware/noise/prj.conf`.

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
    Note over A: PIN CHECK: if registered, s_dev must equal the pinned key

    A->>D: msg 3: s encrypted, then an empty payload or endorsement sealed
    Note over D: decrypts app static key s<br/>mixes DH(e_dev, s_app)

    Note over A,D: Split: two independent AES-256-GCM keys,<br/>one per direction, nonce counters start at 0
```

1. **msg 1 (`e`)**: the app sends a fresh ephemeral key. This is the
   only plaintext message.
2. **msg 2 (`e, ee, s, es`)**: the device answers with its own
   ephemeral and its static key. The static key is encrypted, so a
   passive observer does not learn it. Only the holder of the device's
   static private key can complete the handshake.
3. **msg 3 (`s, se`)**: the app sends its static key encrypted and
   proves possession of it.
4. **Split**: the key material is expanded into two one-way session
   keys. A static key stolen later does not decrypt recorded traffic.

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
not replace registration and it grants no privilege. It only marks the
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

An endorsement is 97 bytes:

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

## Registration ceremony

Registration runs over a completed handshake. The channel is encrypted and
both keys are proven, but neither is pinned. The button press pins them.

```mermaid
sequenceDiagram
    actor U as Operator
    participant A as App
    participant D as Device

    A->>D: connect + Noise XX handshake
    Note over A,D: keys exchanged and proven, neither pinned yet
    A->>D: Register command (sealed)
    D->>D: arm 30 s window, blink matching LED
    U->>D: press matching button (first=low, second=high)
    D->>D: pin the session's app key (settings flash)
    D->>A: Ack (sealed)
    A->>A: pin the device key (secure storage)
    Note over A,D: registered: every future session enforces the pins
```

If the button is not pressed, or the wrong one is, the device answers
`STATUS_UNAUTHENTICATED` and nothing is stored on either side. If the
slot held another client, the press replaces it.

The press may also come first. A short press starts registration mode, and a
`Register` request for that tier that arrives within the 60 s is confirmed
at once.

The app waits 40 s for the `Register` answer, which is longer than the
device's 30 s window.

### USB provisioning

`lib/device noise-provision <low|high>` generates an app identity on the
host, pins its public key into the slot over USB, and prints a QR for
the app to scan. The QR carries the private key, so the label is the
credential. A slot provisioned this way is locked: the ceremony does not
replace it and `Unregister` does not clear it. Only `bc clear` and the
button hold do.

### Enrollment

Enrollment puts a phone's own key into the low slot with nothing pressed
on the device. The device holds a third key, the enrollment key, written
over USB by `lib/device noise-provision enroll`. Its QR is the kit card.

A phone that scans the card opens a session as the enrollment key and
sends `Enroll` with its own low-tier public key. The device pins that
key. The phone does not store the enrollment key.

A session opened with the enrollment key is served `Enroll` and `Close`
and nothing else, so the card grants no access by itself. One enrolled phone is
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

The device accepts one connection and does not advertise while it has
one. `Close` is the last request of a session: the device answers it and
then ends the connection. A phone reports a disconnection made by the
device at once, whereas Android keeps the radio link up for some seconds
after an app's own disconnect call. The device also disconnects a client
that has sent no request for `DEVICE_IDLE_TIMEOUT_SECONDS`
(`firmware/common/src/gatt_service.h`), because a connected client that
sends nothing would prevent every other client from connecting.

## Firmware update

The firmware is updated with Zephyr's MCUmgr and the MCUboot bootloader.
MCUmgr's Bluetooth, UART, and shell transports are not built. Its only
transport is `firmware/common/src/dfu.c`, which takes each MCUmgr frame
from a `McuMgr` command and returns MCUmgr's reply as that command's
response. `McuMgr` needs the high tier, so an update is sent, started,
and confirmed only on a high privilege Noise session, and the image is
encrypted in transit like any other command.

MCUmgr serves the image, OS, and enumeration groups. The settings,
shell, and storage-erase groups are not built, because each would give a
high privilege client over the radio what `lib/device` does over USB,
where holding the cable is the proof of possession. The soak test sends
OS echo, so it needs the high tier registration.

Four checks apply to an image, and none of them depends on the client:

1. `dfu.c` refuses an upload at its first chunk when the image's version
   is not higher than the running image's.
2. MCUboot starts an image only if its Ed25519 signature verifies. On
   the nRF54L15 the public key is in the Key Management Unit, where
   MCUboot can use it and no code can read it. On the other boards the
   MCUboot image contains the key.
3. MCUboot installs an image only if its version is higher than the
   installed one.
4. A new image starts on trial. MCUboot exchanges the slots back at the
   next reset unless the image is confirmed. A client confirms it with
   an MCUmgr command on a session opened with the new firmware, which
   shows that the new firmware still accepts the registration. If no confirm
   arrives within 5 minutes, the device resets itself.

The image is signed and not encrypted at rest, because the firmware
source is public.

The Kotlin, Swift, Flutter, and React Native apps run Nordic's MCUmgr
libraries with a transport that sends each frame through the Noise
session. The MAUI app uses `StonyGrey.McuMgr`, because Nordic has no
library for Windows.

## Attacker outcomes

| Attacker | Outcome |
|---|---|
| Passive sniffer | Ciphertext only. Static keys are encrypted in the handshake, and a key that leaks later does not decrypt past sessions. |
| Impersonating the device to a registered app | Rejected at the message 2 pin check. |
| Impersonating the app to a registered device | The handshake completes, but every command except `Register` and `Close` gets `STATUS_UNAUTHENTICATED`. |
| Tampering with or replaying sealed frames | The frame fails to decrypt. |
| High-privilege command from a low-privilege registration | `STATUS_PERMISSION_DENIED`. |
| Radio-only attacker trying to take a slot | Nothing. Without the button press the pin is unchanged. |
| Active MITM during a registration window | The press pins whichever client sent `Register`. Run the ceremony in a controlled setting. |
| Attacker with physical possession | Out of scope. Possession is the root of trust. A takeover is visible to the displaced client, whose next session fails. |
| Sending a firmware image without a high-privilege registration | `STATUS_PERMISSION_DENIED`, or `STATUS_UNAUTHENTICATED` with no registration. No DFU service is exposed outside the session. |
| A high-privilege client sending an unsigned or older image | MCUboot does not install it, and the running image is unchanged. |
| Forged advertisement status | No effect. Enforcement ignores the advertisement. |
| Passive observer tracking a registered device | The address and the tokens change together, and the serial number is not advertised. |
| Replayed advertisement | The registered client connects and opens IK, which the impostor cannot answer. |
| Active prober tracking a device | Anyone can run XX and read the device's static key. Preventing this would mean restricting the handshake to registration mode. |

## Code

| Piece | MAUI client | Firmware |
|---|---|---|
| Noise | `Secure/Links.cs` over [Torann](https://github.com/stonygrey/torann) | `firmware/noise/src/link.c` |
| Framing | `Core/SegmentLink.cs` | `firmware/common/src/segment.c` |
| Identity tokens | `Secure/AdvertisingIdentity.cs`, `Core/ScannerBase.cs` | `link_adv_tokens` in `link.c`, advertising in `firmware/common/src/app_main.c` |
| Storage | `Zaffre/Services/NoiseCredentialService.cs` | settings flash (`bc/sk`, `bc/pin_lo`, `bc/pin_hi`) |
| Endorsement | `Secure/ClientEndorsement.cs` | Ed25519 verify in `link.c` |
| Crypto primitives | .NET AES-GCM, SHA-256, HMAC; BouncyCastle X25519, Ed25519 | PSA Crypto |

The other client libraries have the same pieces under the same names
([clients.md](clients.md)).

Noise XX is [formally verified](https://noiseexplorer.com). Torann is
validated against the cacophony test vectors. The firmware's responder
in `link.c` is hand-written C.
