// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { utf8Decode, utf8Encode } from '@stonygrey/blueconnect';

import type { CredentialStore } from './credentialStore';

/** The link log's switch and capacity, as they were last set. */
export interface LinkLogSettings {
  /** The switch; null when none is stored. */
  enabled(): Promise<boolean | null>;
  setEnabled(enabled: boolean): Promise<void>;
  /** The capacity in bytes; null when none is stored. */
  capacity(): Promise<number | null>;
  setCapacity(capacity: number): Promise<void>;
}

const enabledKey = 'zaffre.linklog.enabled';
const capacityKey = 'zaffre.linklog.capacity';

/**
 * The settings in the app's `CredentialStore`, which is the one store the app
 * has. Each value is stored as text: `true` or `false`, and the capacity as a
 * decimal count of bytes.
 */
export class StoredLinkLogSettings implements LinkLogSettings {
  constructor(private readonly store: CredentialStore) {}

  async enabled(): Promise<boolean | null> {
    const stored = await this.text(enabledKey);
    if (stored === null) return null;
    if (stored !== 'true' && stored !== 'false') throw new Error(`The stored link log switch is '${stored}'.`);
    return stored === 'true';
  }

  setEnabled(enabled: boolean): Promise<void> {
    return this.store.set(enabledKey, utf8Encode(String(enabled)));
  }

  async capacity(): Promise<number | null> {
    const stored = await this.text(capacityKey);
    if (stored === null) return null;
    if (!/^\d+$/.test(stored)) throw new Error(`The stored link log capacity is '${stored}'.`);
    return Number(stored);
  }

  setCapacity(capacity: number): Promise<void> {
    return this.store.set(capacityKey, utf8Encode(String(capacity)));
  }

  private async text(key: string): Promise<string | null> {
    const bytes = await this.store.get(key);
    return bytes === null ? null : utf8Decode(bytes);
  }
}
