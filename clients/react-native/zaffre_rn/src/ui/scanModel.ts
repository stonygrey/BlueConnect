// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BlueConnectConstants, type Advertisement, type BleScanner } from '@stonygrey/blueconnect';
import type { SelectedDevice } from '../data/selectedDevice';
import { describe } from '../domain/toasts';
import { Observable } from '../state/observable';

/**
 * The device list, sampled from the scanner every 500 ms. Devices that
 * advertise a serial number come first, by name, and the rest follow by id.
 */
export class ScanModel extends Observable {
  devices: Advertisement[] = [];
  scanFailure: string | null = null;
  private sampling: ReturnType<typeof setInterval> | null = null;

  constructor(
    private readonly scanner: BleScanner,
    private readonly selected: SelectedDevice
  ) {
    super();
  }

  async start(): Promise<void> {
    try {
      await this.scanner.start();
    } catch (e) {
      this.scanFailure = describe(e);
      this.notify();
      return;
    }
    this.sampling ??= setInterval(() => {
      const anonymous = BlueConnectConstants.anonymousDeviceName;
      this.devices = [...this.scanner.peripherals].sort((a, b) => {
        const aNamed = a.localName !== anonymous;
        const bNamed = b.localName !== anonymous;
        if (aNamed !== bNamed) return aNamed ? -1 : 1;
        const byName = aNamed ? a.localName.localeCompare(b.localName) : 0;
        return byName !== 0 ? byName : a.id.localeCompare(b.id);
      });
      this.notify();
    }, 500);
  }

  stop(): void {
    if (this.sampling !== null) {
      clearInterval(this.sampling);
      this.sampling = null;
    }
  }

  select(device: Advertisement): void {
    this.selected.select(device.id, device.localName);
  }

  /** True when the device with `id` is in the scan list. */
  isAdvertising(id: string | null): boolean {
    return this.devices.some((d) => d.id === id);
  }
}
