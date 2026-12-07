<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# Scripting

`lib/zaffre run <file>` runs a JavaScript file against a registered device.
The script has one function for each command in
`proto/application.proto`. The engine is Jint, the implementation is
`tools/Zaffre.Cli/Script.cs`, and samples are in
`tools/Zaffre.Cli/samples`.

```bash
% lib/zaffre scan
╭───────────┬──────────┬──────────────────────────────────────┬─────────┬────────────╮
│ Name      │ Model    │ Id                                   │ Signal  │ Registered │
├───────────┼──────────┼──────────────────────────────────────┼─────────┼────────────┤
│ Verdigris │ nRF52840 │ 622CBE53-40CA-CB4A-6AAA-62CCC2B986DD │ -56 dBm │            │
╰───────────┴──────────┴──────────────────────────────────────┴─────────┴────────────╯
% lib/zaffre register --device 622CBE53-40CA-CB4A-6AAA-62CCC2B986DD
Press the second button on the device now. It waits 30 s.
Registered with Verdigris in the high tier. Its id is AEFFF50F7461F6BC.
% lib/zaffre --device AEFFF50F7461F6BC run tools/Zaffre.Cli/samples/temperature.js
Connected to AEFFF50F7461F6BC in the high tier.
25.25 °C
25.00 °C
25.25 °C
25.00 °C
25.00 °C
25.00 °C
25.00 °C
24.25 °C
25.25 °C
25.00 °C
Lowest 24.25 °C, highest 25.25 °C, mean 25.00 °C.
% lib/zaffre register --device AEFFF50F7461F6BC --tier low
Press the first button on the device now. It waits 30 s.
Registered with Verdigris in the low tier. Its id is AEFFF50F7461F6BC.
% lib/zaffre --device AEFFF50F7461F6BC run tools/Zaffre.Cli/samples/check.js
pass getTemperature 25 °C
pass getAdvertisingInterval is refused in the low tier PermissionDenied
pass setAdvertisingInterval is refused in the low tier PermissionDenied
Every check passed.
```

The tool must already be registered with the device (`lib/zaffre register`).
`--device` may be left out when the tool is registered with one device.
`run` has no `--tier`. The script names its tier in `connect`, so that
the command line cannot change what a script tests.
`lib/zaffre run /dev/stdin` reads the script from a pipe.

## Sessions

`connect({ device, tier })` opens a session and keeps it open, and
`disconnect()` closes it. Both options may be left out. `device` takes
the value of `--device`. `tier` is `"high"` or `"low"`, and with none
given it is high when the tool has a high registration with the device and
low otherwise.

A command function uses the open session. With no session open it
connects in the default tier, sends the one command, and disconnects.

The tool has one session at a time, and the session is closed when the
script ends. The device disconnects a session that has sent no command
for `DEVICE_IDLE_TIMEOUT_SECONDS` (`firmware/common/src/gatt_service.h`).

If the link drops during a session (e.g. the device resets), every
command function and `run` throws a `link` error until the script calls
`connect` or `disconnect`.


```js
connect({ tier: "high" })
if (run("update verdigris-nrf52840dk-1.0.1.signed.bin") !== 0) exit(1)
connect({ tier: "high" })
run("mcumgr image list")
```

## Command functions

A function is named as its field is in protobuf JSON, e.g.
`getTemperature` for the `get_temperature` field. The functions are
built from the descriptors of `proto/application.proto` when the script
starts, so a command added to that file needs no change to the tool.

A function takes the command's message as an object and returns the
response as an object. With no argument, the message is empty.

```js
getTemperature()                              // {"temperature":{"celsius":23.25}}
setAdvertisingInterval({ intervalMs: 250 })   // {"advertisingInterval":{"intervalMs":250}}
```

Both objects are in the protobuf JSON form, which has four rules a
script must allow for.

1. A field left out has its default value, and the command still runs.
   `setAdvertisingInterval()` sends an interval of 0, which the device
   refuses with `OutOfRange`. An unknown field name is refused.
2. Bytes are base64 text. `base64(text)` encodes UTF-8 text and
   `text(base64)` decodes it.
3. A 64-bit integer is returned as a string of digits, because a
   JavaScript number holds 53 bits. `BigInt(value)` converts it.
4. A bool is `true` or `false`. 1, 0 and `"true"` are refused.

`getTemperature` is refused with `UnknownOp` on the nRF7002 DK, because
the core that runs the firmware has no temperature sensor.

## Errors

A command that fails throws an `Error`. Its `kind` says where the
failure was, and a script that tests a refusal should check it, as
`refusal()` in `check.js` does.

| `kind` | Cause | Example `message` |
|---|---|---|
| `device` | The device refused the command. The error also has `status` and `detail`. | `The device rejected the request: PermissionDenied (high privilege required)` |
| `usage` | An argument is not valid, or the message is too long to send. | `Unknown field: extra` |
| `state` | The tool cannot run the command as things stand. | `A session is already open. Disconnect first.` |
| `link` | The device was not found, the connection failed, or the session was lost. | `Verdigris is not advertising to the tool. …` |
| `timeout` | The device did not answer within 10 s. | `The command timed out after 10s.` |

The `status` of a refusal is the name of the value in `link.Status`
(e.g. `PermissionDenied`), and `detail` is the device's text (e.g.
`interval_ms must be from 20 to 2000`). A refusal leaves the session
open.

## Other functions

1. `run(line)` runs one command line of the tool, e.g.
   `run("mcumgr os info")`, and returns its exit code. The line is text,
   or an array in which each element is one word, e.g.
   `run(["mcumgr", "os", "echo", 'she said "hi"'])`. A line that fails
   does not throw. The line uses the open session when there is one.
   `register`, `unregister`, `enroll`, and `soak` each make a connection of
   their own, so a line that runs one of them while a session is open
   returns 1. A line cannot start `shell` or `run`.
2. `sleep(milliseconds)` waits.
3. `print(...values)` writes a line to standard output. Text is written
   as it is, and any other value as JSON. `console.log` is the same
   function, and `console.error` writes to standard error.
4. `exit(code)` ends the script at once with that exit code. No
   `finally` block runs, so a script that must restore something at its
   end (e.g. turn the LED off) does so before it calls `exit`.

## Exit code

| Code | Meaning |
|---|---|
| 0 | The script ran to its end, or called `exit(0)`. |
| 1 | The script threw an error it did not catch. |
| 2 | The command line is not valid, the file is not valid JavaScript, or the file could not be read. Nothing in it ran. |
| 130 | Control-C ended the tool. |
| 143 | SIGTERM ended the tool. |
| other | The code the script gave `exit`. |

An error that is not caught is written to standard error with the
script's file name and line. Every failure goes to standard error, so
standard output holds only what the script and its commands print.

## The language

Jint runs current JavaScript. The script is one file with no host
environment: there is no `import`, `require`, `setTimeout`, `fetch`,
`process`, or access to .NET types. Every function of the tool blocks
until it has its result, so nothing runs concurrently.
