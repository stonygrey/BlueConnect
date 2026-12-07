---
name: adapt
description: Adapt this repository to another product. Sets the product's device name, company id, GATT UUIDs, and application ids, and replaces the example commands in the firmware and the clients with the product's own. Use when asked to adapt, fork, rebrand, or customize this code for a different device or project.
---

<!-- Copyright © 2026 Stony Grey LLC. SPDX-License-Identifier: MIT -->

# Adapt the repository to another product

The steps are in the "Adapting it to another device" section of
`README.md`. Read that section and `AGENTS.md` first. This file does not
repeat them. It adds the questions to ask, the order of work, the search
for what is left of the old product, and the checks that end the work.

## Ask before editing

Ask for all of this in one message. Where the person gives no answer,
choose one, and list the choice in the final report.

The product:

- The device name. It is the GAP name, and the update image's file name
  starts with it in lower case.
- The Bluetooth company id. `0xFFFF` is the SIG's test value.
- The GATT UUIDs, or leave to generate them. `lib/product.json` takes
  one base and three 32-bit prefixes, so the three UUIDs differ only in
  their first group.
- Whether the boards change. The model codes in `lib/product.json` and
  the files under `firmware/noise/boards/` change with them.
- Whether the product uses client endorsement
  (`documents/security.md`). If it does not, run no `noise-ca` command.

The apps:

- Which clients the product keeps. A client that is not adapted stops
  compiling when `proto/application.proto` changes, so ask whether to
  adapt or delete each one that is not kept.
- The application id and display name of each app.
- How far the renaming goes. Unless told otherwise, change only the
  application ids and display names, and leave package names,
  namespaces, project names, and the permission prompts as they are.

Each command:

- Its name, and the fields of its request and response with their types
  and units.
- Whether either tier may run it, or the high tier only.
- Each refusal and the `Status` of `proto/link.proto` it returns.
- Any value it keeps across a reset, and that value's default.
- What its card on the Commands page shows.

## Order of work

1. Run `lib/check-toolchain` with the groups for the parts to be built,
   and report what it lists as missing before going on.
2. README step 1. Edit `lib/product.json` and run `lib/generate`.
3. README steps 2 and 3. Then run `lib/build-firmware` for each board
   that `documents/build-deploy.md` names.
4. README step 4. `lib/generate` deletes the generated files of the old
   messages and writes new ones, which are untracked.
5. README step 5, one client at a time. After a client's command file
   changes, build and test that client and fix every reference the
   compiler and the tests report, before starting the next client. The
   example commands are also called from tests, from the MAUI app's
   simulated peripheral, and from the hardware UI tests.
6. The application ids and display names.
7. The documents. `documents/scripting.md`, `documents/clients.md`, and
   `documents/security.md` use the example commands and the device name
   in their examples.

Two things about the firmware step:

- nanopb refuses a request with a field longer than its bound in
  `proto/application.options`, and `application_handle()` then answers
  `STATUS_INVALID_ARGUMENT` before the command's own code runs. A
  command that returns another status for a value that is too long
  needs a decode callback for that field.
- `firmware/noise/prj.conf` enables the sensor API and floating point
  for the example temperature command. Remove a line that no command of
  the product needs.

`tools/Zaffre.Cli/samples` holds sample scripts for the example
commands. Leave them unless the person asks.

## Search for what is left

The old values are in `git show HEAD:lib/product.json` and
`git show HEAD:proto/application.proto`, and the old application ids are
in `git diff`. Search for each one with `git grep -n -I -i`, in every
spelling:

- The device name.
- The company id as `0x` and four hex digits, as a decimal number, and
  as its two bytes with the low byte first.
- Each UUID as a string, and as its sixteen bytes in reverse order,
  both packed (`B3BF995C`) and with spaces (`B3 BF 99 5C`).
- Each application id.
- Each command and message name in snake case, camel case, Pascal case,
  and with hyphens, which is how `lib/zaffre` names a command.

Change each hit, or list it in the report with the reason it stays.

## Checks that end the work

None of these needs a kit, a phone, or a signing identity:

- `lib/generate --check` exits 0.
- `lib/build-firmware` succeeds for each board.
- Every command in the "Commands" section of `AGENTS.md` passes.
- The MAUI app and the Swift app compile. No command in that section
  compiles either one:

  ```bash
  dotnet build clients/maui/Zaffre/Zaffre.csproj -f net11.0-ios \
    -p:RuntimeIdentifier=iossimulator-arm64 -p:EnableCodeSigning=false
  (cd clients/swift/ZaffreSwift && xcodegen generate && xcodebuild \
    -project ZaffreSwift.xcodeproj -scheme ZaffreSwift \
    -destination 'generic/platform=iOS Simulator' \
    CODE_SIGNING_ALLOWED=NO build-for-testing)
  ```

  The Swift build reads `Signing.local.xcconfig`, and an unedited copy
  of `Signing.local.xcconfig.example` is enough for it. The same
  `xcodebuild` command with a simulator as the destination, with
  `-only-testing:ZaffreSwiftTests`, and with `test` in place of
  `build-for-testing` runs the Swift app's unit tests.
- The search above has no hit that is not listed in the report.

Flashing a kit and running the commands on it come next and need the
person. The "Setup and hardware" section and the rules of `AGENTS.md`
say where to stop and ask. With the firmware on a kit, `lib/zaffre
scan`, `lib/zaffre register`, and one `lib/zaffre` call for each command
in each tier show that the product's commands work over the link.

## Report

State what was changed, the new untracked files, each check with its
result, what was not verified and why, and each choice made without an
answer from the person.
