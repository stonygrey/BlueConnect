// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BleTransportError, BlueConnectConstants, InvalidStateError, type Advertisement, type BleScanner } from '@stonygrey/blueconnect';

import { Observable } from '../state/observable';
import { registeredName, type RegisteredDevice, type RegistrationRepository } from './registrationRepository';

/**
 * How recently a device must have advertised to be connected to without
 * waiting for it to advertise again, and how long that wait is.
 */
const seenWithinMs = 5_000;
const findTimeoutMs = 5_000;

/**
 * The device selected in the device list, which every other page works with.
 *
 * The scanner keeps a registered device under one id, so a registered selection
 * survives address changes and is restored when the app next starts. A device
 * the app is not registered with gets a new id after each address change.
 */
export class SelectedDevice extends Observable {
  /** The scanner's id for the selected device; null when none is selected. */
  id: string | null = null;
  /** The name the device advertised when it was selected. */
  private advertisedName = '';
  /** The model code of the selected device's latest advertisement; 0 when none has been received. */
  model = 0;

  constructor(
    private readonly scanner: BleScanner,
    private readonly registrations: RegistrationRepository
  ) {
    super();
    registrations.subscribe(() => this.notify());
  }

  /** The app's record of the selected device; null when the app is not registered with it. */
  get registered(): RegisteredDevice | null {
    return this.registrations.device(this.id);
  }

  /** The name to show; null when no device is selected. A registered device shows the name it advertised when it was registered. */
  get name(): string | null {
    if (this.id === null) return null;
    const registered = this.registered;
    return registered ? registeredName(registered) : this.advertisedName;
  }

  /**
   * Selects the last selected registered device again, once the registrations are
   * loaded. Resolves to the device, or null when there is none.
   */
  async restore(): Promise<RegisteredDevice | null> {
    const device = this.registrations.device(await this.registrations.selectedId());
    if (device !== null && this.id === null) {
      this.id = device.id;
      this.notify();
    }
    return device;
  }

  /**
   * Reads the model code from the scanner's entry for the selected device.
   * The code is kept while the device is connected and not advertising.
   */
  refreshModel(): void {
    const seen = this.id === null ? null : this.scanner.current(this.id);
    if (seen && seen.model !== this.model) {
      this.model = seen.model;
      this.notify();
    }
  }

  /** Selects a device by the id the scanner lists it under. */
  select(id: string, name: string): void {
    this.id = id;
    this.advertisedName = name;
    this.model = this.scanner.current(id)?.model ?? 0;
    if (this.registrations.device(id) !== null) void this.registrations.setSelectedId(id);
    this.notify();
  }

  /**
   * Resolves to the selected device's latest advertisement, to connect to.
   * Rejects when nothing is selected, or when the device is not advertising.
   *
   * A registered device is found by its id, which the scanner works out from its
   * tokens. An unregistered device that was selected by a name with a serial
   * number is also found by that name, because its id is its address, and the
   * address changes when registration mode starts or ends.
   */
  async find(): Promise<Advertisement> {
    const id = this.id;
    if (id === null) {
      throw new InvalidStateError('No device is selected. Select one in the device list.');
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
    const registered = this.registered;
    if (registered !== null) {
      throw new BleTransportError(
        `${registeredName(registered)} is not advertising to this app. It may be out of range, or it may have been reset. To register again, unregister on the Security page first.`
      );
    }
    // An unregistered device has a new id after it changes address, so a
    // selection that has stopped advertising is dropped, and the user
    // selects the device again.
    const name = this.advertisedName;
    this.id = null;
    this.notify();
    throw new BleTransportError(`${name} is no longer advertising. Select a device in the device list.`);
  }

  /**
   * The newest advertisement that carries the selected name, for an unregistered
   * selection whose name has a serial number. The selection moves to its id.
   */
  private findByName(): Advertisement | null {
    if (this.registered !== null || this.advertisedName === BlueConnectConstants.anonymousDeviceName) return null;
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
