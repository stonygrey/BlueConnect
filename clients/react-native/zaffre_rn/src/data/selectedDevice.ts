// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BleTransportError, BlueConnectConstants, InvalidStateError, type Advertisement, type BleScanner } from '@stonygrey/blueconnect';

import { Observable } from '../state/observable';
import { pairedName, type PairedDevice, type PairingRepository } from './pairingRepository';

/**
 * How recently a device must have advertised to be connected to without
 * waiting for it to advertise again, and how long that wait is.
 */
const seenWithinMs = 5_000;
const findTimeoutMs = 5_000;

/**
 * The device selected on the Devices tab, which every other tab works with.
 *
 * The scanner keeps a paired device under one id, so a paired selection
 * survives address changes and is restored when the app next starts. A device
 * the app is not paired with gets a new id after each address change.
 */
export class SelectedDevice extends Observable {
  /** The scanner's id for the selected device; null when none is selected. */
  id: string | null = null;
  /** The name the device advertised when it was selected. */
  private advertisedName = '';

  constructor(
    private readonly scanner: BleScanner,
    private readonly pairings: PairingRepository
  ) {
    super();
    pairings.subscribe(() => this.notify());
  }

  /** The app's record of the selected device; null when the app is not paired with it. */
  get paired(): PairedDevice | null {
    return this.pairings.device(this.id);
  }

  /** The name to show; null when no device is selected. A paired device shows the name it advertised when it was paired. */
  get name(): string | null {
    if (this.id === null) return null;
    const paired = this.paired;
    return paired ? pairedName(paired) : this.advertisedName;
  }

  /**
   * Selects the last selected paired device again, once the pairings are
   * loaded. Resolves to the device, or null when there is none.
   */
  async restore(): Promise<PairedDevice | null> {
    const device = this.pairings.device(await this.pairings.selectedId());
    if (device !== null && this.id === null) {
      this.id = device.id;
      this.notify();
    }
    return device;
  }

  /** Selects a device by the id the scanner lists it under. */
  select(id: string, name: string): void {
    this.id = id;
    this.advertisedName = name;
    if (this.pairings.device(id) !== null) void this.pairings.setSelectedId(id);
    this.notify();
  }

  /**
   * Resolves to the selected device's latest advertisement, to connect to.
   * Rejects when nothing is selected, or when the device is not advertising.
   *
   * A paired device is found by its id, which the scanner works out from its
   * tokens. An unpaired device that was selected by a name with a serial
   * number is also found by that name, because its id is its address, and the
   * address changes when pairing mode starts or ends.
   */
  async find(): Promise<Advertisement> {
    const id = this.id;
    if (id === null) {
      throw new InvalidStateError('No device is selected. Select one on the Devices tab.');
    }
    const now = Date.now();
    const seen = this.scanner.current(id);
    if (seen !== null && now - seen.timestamp <= seenWithinMs) return seen;
    const named = this.findByName();
    if (named !== null) return named;
    if (await this.scanner.seenSince(id, now, findTimeoutMs)) {
      const heard = this.scanner.current(id);
      if (heard !== null) return heard;
    }
    const renamed = this.findByName();
    if (renamed !== null) return renamed;
    const paired = this.paired;
    if (paired !== null) {
      throw new BleTransportError(
        `${pairedName(paired)} is not advertising to this app. It may be out of range, or it may have been reset. To pair again, unpair on the Noise tab first.`
      );
    }
    // An unpaired device has a new id after it changes address, so a
    // selection that has stopped advertising is dropped, and the user
    // selects the device again.
    const name = this.advertisedName;
    this.id = null;
    this.notify();
    throw new BleTransportError(`${name} is no longer advertising. Select a device on the Devices tab.`);
  }

  /**
   * The newest advertisement that carries the selected name, for an unpaired
   * selection whose name has a serial number. The selection moves to its id.
   */
  private findByName(): Advertisement | null {
    if (this.paired !== null || this.advertisedName === BlueConnectConstants.anonymousDeviceName) return null;
    const now = Date.now();
    let found: Advertisement | null = null;
    for (const a of this.scanner.peripherals) {
      if (a.localName !== this.advertisedName || now - a.timestamp > seenWithinMs) continue;
      if (found === null || a.timestamp > found.timestamp) found = a;
    }
    if (found !== null && found.id !== this.id) {
      this.id = found.id;
      this.notify();
    }
    return found;
  }
}
