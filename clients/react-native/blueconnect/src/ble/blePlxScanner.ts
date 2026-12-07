// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { Platform } from 'react-native';
import { BleManager, ScanMode, State, type Device } from 'react-native-ble-plx';

import { parseAdvertisedState, type AdvertisedState, type Advertisement, type PacketDetails } from '../abstractions/advertisement';
import type { BlePeripheral } from '../abstractions/blePeripheral';
import type { BleScanner, ScanEvent } from '../abstractions/bleScanner';
import { defaultOptions, displayName, type BlueConnectOptions } from '../abstractions/blueConnectOptions';
import { BleTransportError, InvalidStateError } from '../abstractions/errors';
import { parseAdStructures, splitJoinedRecord } from '../core/adStructures';
import { AdvertisementRegistry } from '../core/advertisementRegistry';
import { base64Decode } from '../core/base64';
import { IoLog } from '../core/ioLog';
import type { IdentityKey } from '../secure/advertisingIdentity';
import { withTimeout } from '../core/timeout';
import { BlePlxPeripheral } from './blePlxPeripheral';

/**
 * The scanner over react-native-ble-plx, filtered on the BlueConnect service
 * UUID. The library passes the manufacturer data as the packet carries it,
 * company id first, so the status byte is the third byte. Where the library
 * does not report the connectable flag, the device is reported as connectable.
 *
 * What a packet reports beyond that differs by platform, and `packetDetails`
 * passes it to the registry. On Android, `Device.rawScanRecord` is
 * `ScanRecord.getBytes()`: the advertising data followed by the scan
 * response, zero-padded to 62 bytes, with no boundary marked. The scan runs
 * with `legacyScan` true, which the library passes to
 * `ScanSettings.Builder.setLegacy`, so Android reports legacy packets only
 * and the record can be split with `splitJoinedRecord`. On iOS,
 * `rawScanRecord` is the library's JSON of the parsed fields, not the
 * received bytes, so the backend passes the parsed manufacturer data,
 * service UUIDs, and TX power level instead. The library reports no PHY,
 * address type, PDU type, or controller TX power on either platform.
 *
 * On Android the scan runs in low-latency mode; the library's default is
 * low-power mode, and iOS has no scan mode. Android lowers the duty cycle of a
 * scan that has run for 5 minutes, and the scan then reports about a tenth of
 * the advertisements. On Android the scanner therefore stops the scan and
 * starts it again every `restartIntervalMs`. The scan cache is kept across a
 * restart.
 */
export class BlePlxScanner implements BleScanner {
  /** How long `start` waits for the radio to report itself powered on. */
  static readonly powerOnTimeoutMs = 10_000;

  /** Shorter than the 5 minutes after which Android lowers a scan's duty cycle. */
  static readonly restartIntervalMs = 4 * 60_000;

  readonly manager: BleManager;
  private readonly registry = new AdvertisementRegistry(-127, 20);
  private scanning = false;
  private restarts: ReturnType<typeof setInterval> | null = null;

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

  /**
   * Calls `listener` once, when the device is heard at a platform id other
   * than `platformId`. Returns the function that withdraws the listener.
   */
  onHeardAtAnotherAddress(id: string, platformId: string, listener: (advertisement: Advertisement) => void): () => void {
    return this.registry.onHeardAtAnotherAddress(id, platformId, listener);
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
    this.startScan();
    this.scanning = true;
    if (Platform.OS === 'android' && this.restarts === null) {
      this.restarts = setInterval(() => void this.restart(), BlePlxScanner.restartIntervalMs);
    }
  }

  private startScan(): void {
    const options = { allowDuplicates: true, legacyScan: true, scanMode: ScanMode.LowLatency };
    void this.manager.startDeviceScan([this.options.serviceUuid], options, (error, device) => {
      if (error) {
        this.scanning = false;
        return;
      }
      if (device) this.handle(device);
    });
  }

  /**
   * Stops the scan and starts it again. When the scan is not running, the
   * restarts end until `start` is called again. A failed start is not tried
   * again here, because Android refuses an app that starts more than 5 scans
   * in 30 s.
   */
  private async restart(): Promise<void> {
    if (this.scanning) {
      try {
        await this.manager.stopDeviceScan();
        this.startScan();
        return;
      } catch (e) {
        IoLog.warn(`The scan could not be restarted: ${e instanceof Error ? e.message : String(e)}`);
        this.scanning = false;
      }
    }
    if (this.restarts !== null) clearInterval(this.restarts);
    this.restarts = null;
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
    // a name after the device had left registration mode.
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
    this.registry.observe(
      {
        id: this.registry.identify(device.id, state),
        platformId: device.id,
        localName: name,
        isConnectable: device.isConnectable ?? true,
        state,
        dbm: device.rssi ?? 0,
      },
      packetDetails(device, data)
    );
  }
}

/** What the platform reports about the packet beyond the fields of `Observation`. */
function packetDetails(device: Device, manufacturerData: Uint8Array | null): PacketDetails {
  if (Platform.OS === 'android') {
    const record = device.rawScanRecord ? base64Decode(device.rawScanRecord) : null;
    if (record === null) return { isLegacy: true };
    const split = splitJoinedRecord(record);
    if (split !== null) return { isLegacy: true, ...split };
    // The zero padding after the significant part is dropped. A record with
    // a truncated structure is kept whole, so that the bytes past the
    // truncation are still shown.
    const parsed = parseAdStructures(record);
    const end = parsed.truncatedAt === null ? parsed.significantLength : record.length;
    return { isLegacy: true, joinedRecord: record.slice(0, end) };
  }
  return {
    ...(manufacturerData ? { manufacturerData } : {}),
    ...(device.serviceUUIDs ? { serviceUuids: device.serviceUUIDs.map((uuid) => uuid.toUpperCase()) } : {}),
    ...(device.txPowerLevel !== null && device.txPowerLevel !== undefined ? { advertisedTxPower: device.txPowerLevel } : {}),
  };
}
