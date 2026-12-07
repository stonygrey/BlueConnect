// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BlueConnectConstants, type Advertisement, type BleScanner } from '@stonygrey/blueconnect';
import type { SelectedDevice } from '../data/selectedDevice';
import { RssiColours, RssiHistory } from '../domain/rssiHistory';
import { describe } from '../domain/toasts';
import { Observable } from '../state/observable';

/**
 * The device list, sampled from the scanner every 500 ms. Devices that
 * advertise a serial number come first, by name, and the rest follow by id.
 * Each sample is also given to `history`, which takes a reading from it once
 * a second for the signal strength graph.
 */
export class ScanModel extends Observable {
  devices: Advertisement[] = [];
  scanFailure: string | null = null;
  /** The RSSI of each listed device over the last minute. It is a new object after each second's readings. */
  history = RssiHistory.empty;
  /** Which devices have a coloured line in the signal strength graph. A row's marker shows its device's colour. */
  colours = RssiColours.empty;
  /**
   * The ids of the devices whose rows show the advertisement summary. Any
   * number of rows can be expanded, and expansion does not change the
   * selection. The set holds the device id and not the platform id, because
   * the scanner keeps a recognized device under one id when its address
   * changes.
   */
  expanded: ReadonlySet<string> = new Set();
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
      this.history = this.history.add(
        Date.now(),
        this.devices.map((device) => ({ id: device.id, dbm: device.rssi.valueDbm, heard: device.timestamp }))
      );
      this.selected.refreshModel();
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

  /** Gives the device's line in the signal strength graph a colour, or makes it grey again. */
  toggleColour(id: string): void {
    this.colours = this.colours.toggle(id);
    this.notify();
  }

  /** Expands the device's row, or collapses it when it is expanded. */
  toggleExpanded(id: string): void {
    const expanded = new Set(this.expanded);
    if (!expanded.delete(id)) expanded.add(id);
    this.expanded = expanded;
    this.notify();
  }

  /** True when the device with `id` is in the scan list. */
  isAdvertising(id: string | null): boolean {
    return this.devices.some((d) => d.id === id);
  }
}
