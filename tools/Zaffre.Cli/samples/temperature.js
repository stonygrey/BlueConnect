// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT
// Reads the device's temperature once a second for ten seconds, and prints
// each reading, then the lowest, the highest, and the mean.
//
//   lib/zaffre run tools/Zaffre.Cli/samples/temperature.js
//
// Add --device with a name or an id when the tool is registered with more than
// one device. getTemperature runs in either tier, so the session is in the
// default tier. All the readings use one session.

const session = connect();
print("Connected to", session.device, "in the", session.tier, "tier.");

const readings = [];

try {
    for (let i = 0; i < 10; i++) {
        const celsius = getTemperature().temperature.celsius;
        print(celsius.toFixed(2), "°C");
        readings.push(celsius);
        sleep(1000);
    }
} finally {
    // This runs when a command in the loop throws as well.
    disconnect();
}

const mean = readings.reduce((sum, celsius) => sum + celsius, 0) / readings.length;
print("Lowest", Math.min(...readings).toFixed(2), "°C, highest", Math.max(...readings).toFixed(2), "°C, mean", mean.toFixed(2), "°C.");
