// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { Platform } from 'react-native';
import { ConnectionPriority, type Device, type Subscription } from 'react-native-ble-plx';

import type { Advertisement } from '../abstractions/advertisement';
import type { BlePeripheral, ConnectionState, ThroughputControl } from '../abstractions/blePeripheral';
import { BlueConnectConstants, type BlueConnectOptions } from '../abstractions/blueConnectOptions';
import { BleTimeoutError, BleTransportError, InvalidStateError } from '../abstractions/errors';
import { base64Decode, base64Encode } from '../core/base64';
import { IoLog } from '../core/ioLog';
import { runConnectRetry } from '../core/connectRetry';
import { ReceiveQueue } from '../core/receiveQueue';
import { DeadlineExceeded, withTimeout } from '../core/timeout';
import type { BlePlxScanner } from './blePlxScanner';

/**
 * One GATT connection through react-native-ble-plx. The library queues GATT
 * operations itself and returns promises, so this class only orders them:
 * connect, settle the MTU, discover, subscribe, then one write at a time.
 * Values cross the bridge as base64 strings.
 */
export class BlePlxPeripheral implements BlePeripheral, ThroughputControl {
  private readonly received = new ReceiveQueue();
  private readonly listeners = new Set<(state: ConnectionState) => void>();
  private device: Device | null = null;
  private values: Subscription | null = null;
  private disconnection: Subscription | null = null;
  private connected = false;
  private closed = false;
  private payloadMtu = 0;
  /** The platform id of the current or the last connect attempt. */
  private target: string;

  /**
   * How recent the last advertisement must be for a connect to start at once,
   * and how long a connect waits to hear the device otherwise. Both values were
   * found by trial.
   */
  private static readonly heardWithinMs = 2_000;
  private static readonly waitToBeHeardMs = 3_000;

  /** `initial` is the advertisement this peripheral was created from. */
  constructor(
    private readonly scanner: BlePlxScanner,
    private readonly initial: Advertisement,
    private readonly options: BlueConnectOptions
  ) {
    this.target = initial.platformId;
  }

  /**
   * The device's latest advertisement. Once the scanner has dropped the
   * device, it is the advertisement this peripheral was created from.
   */
  get advertisement(): Advertisement {
    return this.scanner.current(this.initial.id) ?? this.initial;
  }

  get isConnected(): boolean {
    return this.connected;
  }

  get mtu(): number {
    return this.connected ? this.payloadMtu : 0;
  }

  onStateChange(listener: (state: ConnectionState) => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  async connect(): Promise<void> {
    if (this.closed) {
      throw new InvalidStateError('The peripheral has been closed.');
    }
    await runConnectRetry(
      this.options,
      this.advertisement.localName,
      () => {
        const seen = this.scanner.lastSeen(this.initial.id);
        return seen !== null && Date.now() - seen <= BlueConnectConstants.scannerExpirationMs;
      },
      (timeoutMs) => this.connectOnce(timeoutMs)
    );
  }

  private async connectOnce(timeoutMs: number): Promise<void> {
    // The device changes address from time to time and does not advertise while
    // connected, so an old advertisement may hold an address it has left. The
    // attempt waits a moment to hear the device again, then goes ahead with the
    // address it has.
    if (this.scanner.isScanning) {
      await this.scanner.seenSince(this.initial.id, Date.now() - BlePlxPeripheral.heardWithinMs, BlePlxPeripheral.waitToBeHeardMs);
    }
    this.scanner.register(this.initial.id);
    const attempt = { abandoned: false };
    try {
      await withTimeout(this.connectCore(attempt), timeoutMs);
      this.connected = true;
      this.emit('connected');
    } catch (e) {
      attempt.abandoned = true;
      await this.abortConnect();
      if (e instanceof DeadlineExceeded) {
        throw new BleTimeoutError(`Connecting to '${this.advertisement.localName}' timed out after ${Math.round(timeoutMs / 1000)}s.`);
      }
      throw e;
    }
  }

  /**
   * Connects to the platform id in the device's latest advertisement. A
   * recognized device keeps its id when it changes address, so the platform
   * id is read for each connection.
   *
   * A connection to an address the device has left is never made, and the
   * attempt would run until the connect timeout. When the scanner hears the
   * device at another address while a connection is pending, the pending
   * connection is cancelled and one to the new address is started at once.
   * `connectOnce` sets `attempt.abandoned` when it gives the attempt up, and
   * no connection is started after that.
   */
  private async openDevice(attempt: { readonly abandoned: boolean }): Promise<Device> {
    for (;;) {
      const target = this.advertisement.platformId;
      this.target = target;
      let stopListening = (): void => {};
      const moved = new Promise<Advertisement>((resolve) => {
        stopListening = this.scanner.onHeardAtAnotherAddress(this.initial.id, target, resolve);
      });
      const connect = this.scanner.manager.connectToDevice(target, { timeout: this.options.connectTimeoutMs });
      let elsewhere: Advertisement;
      try {
        const first = await Promise.race([connect.then((device) => ({ device })), moved.then((advertisement) => ({ advertisement }))]);
        if ('device' in first) return first.device;
        elsewhere = first.advertisement;
      } finally {
        stopListening();
      }
      // The cancelled connection rejects, and the rejection is dropped here.
      connect.catch(() => undefined);
      IoLog.info(`'${elsewhere.localName}' changed address from ${target} to ${elsewhere.platformId} during the connect. Connecting to the new address.`);
      await this.abortConnect();
      if (attempt.abandoned) {
        throw new BleTransportError('The connect attempt was given up.');
      }
    }
  }

  private async connectCore(attempt: { readonly abandoned: boolean }): Promise<void> {
    let device = await this.openDevice(attempt);
    this.device = device;
    this.disconnection?.remove();
    this.disconnection = device.onDisconnected(() => {
      if (this.connected) {
        this.connected = false;
        this.emit('disconnected');
        this.received.close(new BleTransportError('Peripheral disconnected.'));
      }
    });
    device = await device.discoverAllServicesAndCharacteristics();
    // iOS negotiates the ATT MTU itself and the library reports it; Android
    // negotiates on request. The usable payload is 3 less.
    if (Platform.OS === 'android') {
      try {
        device = await device.requestMTU(247);
      } catch {
        // The default of 23 stays in force.
      }
    }
    const att = device.mtu > 0 ? device.mtu : 23;
    this.payloadMtu = Math.max(20, att - 3);
    this.device = device;
    const characteristics = await device.characteristicsForService(this.options.serviceUuid).catch(() => null);
    if (characteristics === null) {
      throw new BleTransportError(`Peripheral does not expose GATT service ${this.options.serviceUuid}.`);
    }
    if (!characteristics.some((c) => sameUuid(c.uuid, this.options.rxCharacteristicUuid))) {
      throw new BleTransportError(`RX characteristic ${this.options.rxCharacteristicUuid} not found.`);
    }
    if (!characteristics.some((c) => sameUuid(c.uuid, this.options.txCharacteristicUuid))) {
      throw new BleTransportError(`TX characteristic ${this.options.txCharacteristicUuid} not found.`);
    }
    this.values?.remove();
    this.values = device.monitorCharacteristicForService(this.options.serviceUuid, this.options.txCharacteristicUuid, (error, characteristic) => {
      if (error || !characteristic?.value) return;
      const bytes = base64Decode(characteristic.value);
      if (bytes) this.received.push(bytes);
    });
  }

  async disconnect(): Promise<void> {
    if (!this.connected) return;
    await this.scanner.manager.cancelDeviceConnection(this.target);
    this.connected = false;
    this.emit('disconnected');
  }

  read(timeoutMs?: number): Promise<Uint8Array | null> {
    return this.received.pop(timeoutMs);
  }

  /**
   * Android grants a 7.5 to 15 ms connection interval on this request and
   * keeps 30 to 50 ms without it. iOS has no such call.
   */
  async requestHighThroughput(): Promise<void> {
    if (Platform.OS !== 'android' || this.device === null) return;
    try {
      await this.device.requestConnectionPriority(ConnectionPriority.High);
    } catch {
      // The interval Android chose stays in force.
    }
  }

  async write(bytes: Uint8Array): Promise<void> {
    const device = this.device;
    if (!this.connected || device === null) {
      throw new InvalidStateError('Peripheral is not connected.');
    }
    const chunk = Math.max(1, this.payloadMtu);
    for (let offset = 0; offset < bytes.length; offset += chunk) {
      const end = Math.min(offset + chunk, bytes.length);
      const value = base64Encode(bytes.subarray(offset, end));
      // Only the last value of a call is acknowledged. The device confirms
      // it after it has taken the values before it, so the call is paced as
      // a whole and not one value at a time.
      if (end === bytes.length) {
        await device.writeCharacteristicWithResponseForService(this.options.serviceUuid, this.options.rxCharacteristicUuid, value);
      } else {
        await device.writeCharacteristicWithoutResponseForService(this.options.serviceUuid, this.options.rxCharacteristicUuid, value);
      }
    }
  }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    if (this.connected) {
      try {
        await withTimeout(this.disconnect(), 5_000);
      } catch {
        // Teardown must not throw; the cleanup below still runs.
      }
    } else {
      await this.abortConnect();
    }
    this.values?.remove();
    this.values = null;
    this.disconnection?.remove();
    this.disconnection = null;
    this.scanner.unregister(this.initial.id);
    this.received.close(new BleTransportError('The peripheral has been closed.'));
    this.listeners.clear();
  }

  private async abortConnect(): Promise<void> {
    try {
      await withTimeout(this.scanner.manager.cancelDeviceConnection(this.target), 5_000);
    } catch {
      // Best effort; the attempt already failed.
    }
  }

  private emit(state: ConnectionState): void {
    for (const listener of Array.from(this.listeners)) {
      listener(state);
    }
  }
}

function sameUuid(a: string, b: string): boolean {
  return a.toLowerCase() === b.toLowerCase();
}
