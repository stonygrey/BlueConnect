// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT
// Checks the device's answers to the low privilege commands, and that it
// refuses the high privilege commands in a low privilege session. The tool
// exits with 0 when every check passes and with 1 when one fails.
//
//   lib/zaffre run tools/Zaffre.Cli/samples/check.js && echo passed
//
// The tool must be registered with the device in the low tier. Add --device with
// a name or an id when the tool is registered with more than one device.

let failures = 0;

function check(name, passed, detail) {
    print(passed ? "pass" : "FAIL", name, detail ?? "");
    if (!passed) failures++;
}

// Runs a command that the device is expected to refuse, and returns the
// error. A failure of the link is not a refusal, so it is thrown again.
function refusal(command) {
    try {
        command();
    } catch (error) {
        if (error.kind === "device") return error;
        throw error;
    }
    return null;
}

connect({ tier: "low" });

// The nRF7002 DK has no temperature sensor on the core that runs the
// firmware, and refuses the command.
let celsius = null;
const unread = refusal(() => { celsius = getTemperature().temperature.celsius; });
if (unread !== null) {
    print("The device refused getTemperature with", unread.status + ":", unread.detail);
} else {
    check("getTemperature", Number.isFinite(celsius), celsius + " °C");
}

const read = refusal(() => getAdvertisingInterval());
check("getAdvertisingInterval is refused in the low tier", read !== null && read.status === "PermissionDenied", read ? read.status : "the device ran it");

// 100 ms is the interval of a new device, so a device that ran the command
// would be left with its default.
const written = refusal(() => setAdvertisingInterval({ intervalMs: 100 }));
check("setAdvertisingInterval is refused in the low tier", written !== null && written.status === "PermissionDenied", written ? written.status : "the device ran it");

disconnect();

print(failures === 0 ? "Every check passed." : failures + " checks failed.");
exit(failures === 0 ? 0 : 1);
