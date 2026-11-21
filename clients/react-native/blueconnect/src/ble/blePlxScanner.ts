// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BleManager, State, type Device } from 'react-native-ble-plx';

import { parseAdvertisedState, type AdvertisedState, type Advertisement } from '../abstractions/advertisement';
import type { BlePeripheral } from '../abstractions/blePeripheral';
import type { BleScanner, ScanEvent } from '../abstractions/bleScanner';
import { defaultOptions, displayName, type BlueConnectOptions } from '../abstractions/blueConnectOptions';
import { BleTransportError, InvalidStateError } from '../abstractions/errors';
import { AdvertisementRegistry } from '../core/advertisementRegistry';
import { base64Decode } from '../core/base64';
import type { IdentityKey } from '../secure/advertisingIdentity';
import { withTimeout } from '../core/timeout';
import { BlePlxPeripheral } from './blePlxPeripheral';

/**
 * The scanner over react-native-ble-plx, filtered on the Verdigris service
 * UUID. The library passes the manufacturer data as the packet carries it,
 * company id first, so the status byte is the third byte. Where the library
 * does not report the connectable flag, the device is reported as connectable.
 */
export class BlePlxScanner implements BleScanner {
  /** How long `start` waits for the radio to report itself powered on. */
  static readonly powerOnTimeoutMs = 10_000;

  readonly manager: BleManager;
  private readonly registry = new AdvertisementRegistry(-127, 20);
  private scanning = false;

  constructor(
    readonly options: BlueConnectOptions = defaultOptions,
    manager?: BleManager
  ) {
    this.manager = manager ?? new BleManager();
  }

  get peripherals(): Advertisement[] {
    return this.registry.peripherals;
  }

  get isScanning(): boolean {
    return this.scanning;
  }

  onEvent(listener: (event: ScanEvent) => void): () => void {
    return this.registry.onEvent(listener);
  }

  get identityKeys(): IdentityKey[] {
    return this.registry.identityKeys;
  }

  set identityKeys(value: IdentityKey[]) {
    this.registry.identityKeys = value;
  }

  lastSeen(id: string): number | null {
    return this.registry.lastSeen(id);
  }

  current(id: string): Advertisement | null {
    return this.registry.current(id);
  }

  seenSince(id: string, sinceMs: number, timeoutMs: number): Promise<boolean> {
    return this.registry.seenSince(id, sinceMs, timeoutMs);
  }

  async start(): Promise<void> {
    if (this.scanning) return;
    // The first use of the manager makes iOS ask for the Bluetooth
    // permission; the state settles once the user has answered.
    const state = await this.waitForRadio();
    if (state === State.Unsupported || state === State.Unauthorized) {
      throw new BleTransportError(`Bluetooth is unavailable: ${state}.`);
    }
    if (state === State.PoweredOff) {
      throw new BleTransportError('Bluetooth is disabled.');
    }
    this.manager.startDeviceScan([this.options.serviceUuid], { allowDuplicates: true }, (error, device) => {
      if (error) {
        this.scanning = false;
        return;
      }
      if (device) this.handle(device);
    });
    this.scanning = true;
  }

  createPeripheral(advertisement: Advertisement): BlePeripheral {
    const cached = this.registry.current(advertisement.id);
    if (cached === null) {
      throw new InvalidStateError(`'${advertisement.localName}' (${advertisement.id}) is no longer in the scan cache.`);
    }
    return new BlePlxPeripheral(this, cached, this.options);
  }

  /** Marks a device as connecting so that the registry does not expire it. */
  register(id: string): void {
    this.registry.register(id);
  }

  unregister(id: string): void {
    this.registry.unregister(id);
  }

  /** The first state that is not `Unknown` or `Resetting`. */
  private waitForRadio(): Promise<State> {
    return withTimeout(
      new Promise<State>((resolve) => {
        const subscription = this.manager.onStateChange((state) => {
          if (state !== State.Unknown && state !== State.Resetting) {
            subscription.remove();
            resolve(state);
          }
        }, true);
      }),
      BlePlxScanner.powerOnTimeoutMs
    );
  }

  private handle(device: Device): void {
    // The name comes from the advertisement only. `device.name` is the
    // platform's cached copy of the GAP name on iOS, and it would still show
    // a name after the device had left pairing mode.
    const name = displayName(device.localName);
    // A packet without the manufacturer data leaves the last status and
    // tokens in place.
    let state: AdvertisedState | null = null;
    const data = device.manufacturerData ? base64Decode(device.manufacturerData) : null;
    if (data && data.length >= 3) {
      const companyId = data[0] | (data[1] << 8);
      if (companyId === this.options.manufacturerCompanyId) {
        state = parseAdvertisedState(data.subarray(2));
      }
    }
    this.registry.observe({
      id: this.registry.identify(device.id, state),
      platformId: device.id,
      localName: name,
      isConnectable: device.isConnectable ?? true,
      state,
      dbm: device.rssi ?? 0,
    });
  }
}
