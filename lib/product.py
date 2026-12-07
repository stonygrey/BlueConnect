# Copyright © 2026 Stony Grey LLC.
# SPDX-License-Identifier: MIT
#
# The product step of lib/generate. Reads lib/product.json and writes the
# product's values into the firmware and the five client libraries:
#
#   firmware/common/src/product.h        company id and GATT UUIDs
#   firmware/noise/prj.conf              CONFIG_BT_DEVICE_NAME line
#   lib/build-update-image               IMAGE_PREFIX line
#   ProductConstants in each library     name, company id, UUIDs, models
#
# Whole files are written over. In prj.conf and build-update-image only the
# one line is replaced. With --check nothing is written, and the exit status
# is 1 when a file differs from what lib/product.json gives.
#
# lib/generate runs it. Usage: python3 lib/product.py [--check]

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

NOTICE = "Written by lib/generate from lib/product.json. Edit lib/product.json and run\nlib/generate instead of editing this file."


def fail(message):
    sys.exit(f"lib/product.json: {message}")


def text(name, value):
    # The value goes into C, C#, Swift, Kotlin, Dart, and TypeScript string
    # literals and a Kconfig string unescaped, so quotes and backslashes are
    # refused.
    if not isinstance(value, str) or not re.fullmatch(r"[ -~]+", value) or re.search(r"[\"'\\$`]", value):
        fail(f"{name} must be printable ASCII without quotes, backslashes, $ or `")
    return value


def hex_field(name, value, digits):
    if not isinstance(value, str) or not re.fullmatch(rf"[0-9A-Fa-f]{{{digits}}}", value):
        fail(f"{name} must be {digits} hex digits")
    return value.upper()


def load():
    with open(os.path.join(ROOT, "lib", "product.json"), encoding="utf-8") as f:
        product = json.load(f)
    if set(product) != {"deviceName", "manufacturerCompanyId", "gatt", "models"}:
        fail("has the keys deviceName, manufacturerCompanyId, gatt, and models, and no others")
    company = product["manufacturerCompanyId"]
    if not isinstance(company, str) or not company.lower().startswith("0x"):
        fail("manufacturerCompanyId must be 0x and four hex digits")
    gatt = product["gatt"]
    if not isinstance(gatt, dict) or set(gatt) != {"base", "service", "rx", "tx"}:
        fail("gatt has the keys base, service, rx, and tx, and no others")
    base = gatt["base"]
    if not isinstance(base, str) or not re.fullmatch(r"[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", base):
        fail("gatt.base must be the last four groups of a UUID, as in 465F-4625-94D8-37EC5C99BFB3")
    models = product["models"]
    if not isinstance(models, dict) or not models:
        fail("models must map at least one model code to a name")
    # The model code is three bits of the status byte, and 0 states no model.
    for code in models:
        if code not in {"1", "2", "3", "4", "5", "6", "7"}:
            fail(f"model code {code} is not 1 to 7")
    return {
        "name": text("deviceName", product["deviceName"]),
        "company": int(hex_field("manufacturerCompanyId", company[2:], 4), 16),
        "base": base.upper(),
        "prefixes": [hex_field(f"gatt.{k}", gatt[k], 8) for k in ("service", "rx", "tx")],
        "models": sorted((int(code), text(f"models.{code}", name)) for code, name in models.items()),
    }


def comment(lines, prefix):
    return "\n".join((prefix + line).rstrip() for line in lines.split("\n"))


def c_header(p):
    w1, w2, w3, w48 = p["base"].lower().split("-")
    uuids = "\n".join(
        f"#define LINK_{role}_UUID_VAL \\\n\tBT_UUID_128_ENCODE(0x{prefix.lower()}, 0x{w1}, 0x{w2}, 0x{w3}, 0x{w48})"
        for role, prefix in zip(("SVC", "RX", "TX"), p["prefixes"]))
    return f"""/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

{comment(NOTICE, " * ").replace(" * ", "/* ", 1)}
 *
 * PRODUCT_COMPANY_ID leads the manufacturer data of the advertisement. The
 * UUIDs are the link's GATT service, its RX characteristic (the central
 * writes), and its TX characteristic (the peripheral notifies).
 */
#ifndef PRODUCT_H_
#define PRODUCT_H_

#include <zephyr/bluetooth/uuid.h>

#define PRODUCT_COMPANY_ID 0x{p["company"]:04X}

{uuids}

#endif /* PRODUCT_H_ */
"""


def uuid(p, i):
    return f"{p['prefixes'][i]}-{p['base']}"


def csharp(p):
    models = "\n".join(f'        [{code}] = "{name}",' for code, name in p["models"])
    return f"""// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

{comment(NOTICE, "// ")}

namespace StonyGrey.BlueConnect.Abstractions;

/// <summary>The values of lib/product.json, which the firmware also has.</summary>
public static class ProductConstants
{{
    /// <summary>The product's name, which an app shows for a device.</summary>
    public const string DeviceName = "{p["name"]}";

    /// <summary>The company id that leads the manufacturer data of the advertisement.</summary>
    public const ushort ManufacturerCompanyId = 0x{p["company"]:04X};

    public const string ServiceUuid = "{uuid(p, 0)}";

    public const string RxCharacteristicUuid = "{uuid(p, 1)}";

    public const string TxCharacteristicUuid = "{uuid(p, 2)}";

    /// <summary>The name of each model code that the advertisement can carry.</summary>
    public static readonly IReadOnlyDictionary<int, string> Models = new Dictionary<int, string>
    {{
{models}
    }};
}}
"""


def swift(p):
    models = "\n".join(f'        {code}: "{name}",' for code, name in p["models"])
    return f"""// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

{comment(NOTICE, "// ")}

/// The values of lib/product.json, which the firmware also has.
public enum ProductConstants {{
    /// The product's name, which an app shows for a device.
    public static let deviceName = "{p["name"]}"
    /// The company id that leads the manufacturer data of the advertisement.
    public static let manufacturerCompanyId: UInt16 = 0x{p["company"]:04X}
    public static let serviceUuid = "{uuid(p, 0)}"
    public static let rxCharacteristicUuid = "{uuid(p, 1)}"
    public static let txCharacteristicUuid = "{uuid(p, 2)}"
    /// The name of each model code that the advertisement can carry.
    public static let models: [Int: String] = [
{models}
    ]
}}
"""


def kotlin(p):
    models = "\n".join(f'        {code} to "{name}",' for code, name in p["models"])
    return f"""// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

{comment(NOTICE, "// ")}

package com.stonygrey.blueconnect.abstractions

/** The values of lib/product.json, which the firmware also has. */
object ProductConstants {{
    /** The product's name, which an app shows for a device. */
    const val DEVICE_NAME = "{p["name"]}"

    /** The company id that leads the manufacturer data of the advertisement. */
    const val MANUFACTURER_COMPANY_ID = 0x{p["company"]:04X}
    const val SERVICE_UUID = "{uuid(p, 0)}"
    const val RX_CHARACTERISTIC_UUID = "{uuid(p, 1)}"
    const val TX_CHARACTERISTIC_UUID = "{uuid(p, 2)}"

    /** The name of each model code that the advertisement can carry. */
    val MODELS: Map<Int, String> = mapOf(
{models}
    )
}}
"""


def dart(p):
    models = "\n".join(f"    {code}: '{name}'," for code, name in p["models"])
    return f"""// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

{comment(NOTICE, "// ")}

/// The values of lib/product.json, which the firmware also has.
abstract final class ProductConstants {{
  /// The product's name, which an app shows for a device.
  static const deviceName = '{p["name"]}';

  /// The company id that leads the manufacturer data of the advertisement.
  static const manufacturerCompanyId = 0x{p["company"]:04X};
  static const serviceUuid = '{uuid(p, 0)}';
  static const rxCharacteristicUuid = '{uuid(p, 1)}';
  static const txCharacteristicUuid = '{uuid(p, 2)}';

  /// The name of each model code that the advertisement can carry.
  static const models = <int, String>{{
{models}
  }};
}}
"""


def typescript(p):
    models = "\n".join(f"  {code}: '{name}'," for code, name in p["models"])
    return f"""// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

{comment(NOTICE, "// ")}

/** The name of each model code that the advertisement can carry. */
const models: Readonly<Record<number, string>> = {{
{models}
}};

/** The values of lib/product.json, which the firmware also has. */
export const ProductConstants = {{
  /** The product's name, which an app shows for a device. */
  deviceName: '{p["name"]}',
  /** The company id that leads the manufacturer data of the advertisement. */
  manufacturerCompanyId: 0x{p["company"]:04x},
  serviceUuid: '{uuid(p, 0)}',
  rxCharacteristicUuid: '{uuid(p, 1)}',
  txCharacteristicUuid: '{uuid(p, 2)}',
  models,
}} as const;
"""


def replace_line(path, pattern, line):
    with open(os.path.join(ROOT, path), encoding="utf-8") as f:
        current = f.read()
    replaced, count = re.subn(pattern, line, current, flags=re.MULTILINE)
    if count != 1:
        sys.exit(f"{path}: expected one line matching {pattern}, found {count}")
    return replaced


def outputs(p):
    image_prefix = p["name"].lower().replace(" ", "-")
    return {
        "firmware/common/src/product.h": c_header(p),
        "firmware/noise/prj.conf": replace_line(
            "firmware/noise/prj.conf", r'^CONFIG_BT_DEVICE_NAME=".*"$', f'CONFIG_BT_DEVICE_NAME="{p["name"]}"'),
        "lib/build-update-image": replace_line(
            "lib/build-update-image", r'^IMAGE_PREFIX=".*"$', f'IMAGE_PREFIX="{image_prefix}"'),
        "clients/maui/StonyGrey/BlueConnect/Abstractions/ProductConstants.cs": csharp(p),
        "clients/swift/BlueConnect/Sources/BlueConnect/Abstractions/ProductConstants.swift": swift(p),
        "clients/kotlin/blueconnect/src/main/kotlin/com/stonygrey/blueconnect/abstractions/ProductConstants.kt": kotlin(p),
        "clients/flutter/blueconnect/lib/src/abstractions/product_constants.dart": dart(p),
        "clients/react-native/blueconnect/src/abstractions/productConstants.ts": typescript(p),
    }


def main():
    check = sys.argv[1:] == ["--check"]
    if sys.argv[1:] and not check:
        sys.exit("Usage: python3 lib/product.py [--check]")
    stale = []
    for path, content in outputs(load()).items():
        full = os.path.join(ROOT, path)
        try:
            with open(full, encoding="utf-8") as f:
                current = f.read()
        except FileNotFoundError:
            current = None
        if current == content:
            continue
        stale.append(path)
        if not check:
            with open(full, "w", encoding="utf-8") as f:
                f.write(content)
    if check and stale:
        print("Stale; run lib/generate: " + ", ".join(stale), file=sys.stderr)
        sys.exit(1)
    if not check:
        print("product: " + (", ".join(stale) if stale else "no change"))


if __name__ == "__main__":
    main()
