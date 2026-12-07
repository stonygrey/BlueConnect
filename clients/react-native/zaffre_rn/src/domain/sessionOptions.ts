// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { defaultOptions, type BlueConnectOptions } from '@stonygrey/blueconnect';

/**
 * The options a session is created with. Each object that creates a session
 * (e.g. `DeviceSession` and `CommandRunner`) has this one object and reads
 * `current` when it creates one. `LinkCapture` replaces `current` when the
 * link log's switch changes, so the next session has the new value.
 */
export class SessionOptions {
  current: BlueConnectOptions = defaultOptions;
}
