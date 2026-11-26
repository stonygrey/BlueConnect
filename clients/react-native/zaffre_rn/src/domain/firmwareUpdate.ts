// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import {
  BlueConnectError,
  VerdigrisError,
  VerdigrisPeripheral,
  isThroughputControl,
  type BleScanner,
  type BlueConnectOptions,
} from '@stonygrey/blueconnect';
import { FirmwareUpdater, type UpdateStep } from '@stonygrey/blueconnect-dfu';

import type { PairingRepository } from '../data/pairingRepository';
import type { SelectedDevice } from '../data/selectedDevice';
import { Observable } from '../state/observable';
import type { CommandRunner } from './commandRunner';
import { NoiseMcuMgrLink } from './noiseMcuMgrLink';

/** A firmware image the user chose: the file's name, its bytes, and the version and hash in its MCUboot header. */
export interface FirmwareImage {
  readonly name: string;
  readonly bytes: Uint8Array;
  readonly version: string;
  readonly hash: Uint8Array;
}

/**
 * After a reset the device takes time to exchange its image slots and start
 * advertising. A device that is not found is looked for again until this
 * time has passed.
 */
const reappearMs = 90_000;

const stepText: Record<UpdateStep, string> = {
  checking: 'Checking the device',
  uploading: 'Uploading',
  testing: 'Marking the image for a trial start',
  resetting: 'Restarting',
  confirming: 'Confirming',
};

/**
 * Updates the selected device's firmware. Nordic's library, in the
 * `blueconnect-dfu` module, uploads the image to the second slot, marks it for
 * one trial start, resets the device, and confirms the image once the device
 * answers again. Its frames go through `NoiseMcuMgrLink`, so each one is a
 * command on a high privilege Noise session.
 *
 * The confirm is sent on a session opened with the new firmware. If the new
 * firmware cannot open that session, no confirm is sent, and the device goes
 * back to the previous image.
 */
export class FirmwareUpdate extends Observable {
  /** The version the device reported; null before it has been read. */
  deviceVersion: string | null = null;
  image: FirmwareImage | null = null;
  isRunning = false;
  /** Upload progress from 0 to 1; null outside the upload. */
  progress: number | null = null;
  /** The line under the progress bar: the step, the result, or the failure. */
  status = '';

  private readonly updater: FirmwareUpdater;

  constructor(
    private readonly scanner: BleScanner,
    private readonly options: BlueConnectOptions,
    private readonly pairings: PairingRepository,
    private readonly selected: SelectedDevice,
    private readonly commands: CommandRunner
  ) {
    super();
    this.updater = new FirmwareUpdater(new NoiseMcuMgrLink(() => this.open()));
  }

  /** Reads the MCUboot header of a chosen file. A file that is not a signed image is refused. */
  choose(name: string, bytes: Uint8Array): void {
    try {
      const info = this.updater.parseImage(bytes);
      this.image = { name, bytes, version: info.version ?? '', hash: info.hash };
      this.status = '';
    } catch {
      this.image = null;
      this.status = `${name} is not a signed firmware image.`;
    }
    this.notify();
  }

  /** Reads the version of the image the device is running. */
  readVersion(): Promise<void> {
    return this.commands.exclusive(async () => {
      this.deviceVersion = (await this.updater.readRunning()).version;
      this.notify();
    });
  }

  async start(): Promise<void> {
    const image = this.image;
    if (image === null) return;
    await this.commands.exclusive(async () => {
      this.isRunning = true;
      this.progress = null;
      this.status = 'Starting';
      this.notify();
      try {
        const failure = await this.updater.update(
          image.bytes,
          (step) => {
            this.status = stepText[step];
            this.progress = step === 'uploading' ? 0 : null;
            this.notify();
          },
          (sent, length) => {
            this.progress = sent / length;
            this.status = `Uploading ${Math.floor(this.progress * 100)}%`;
            this.notify();
          }
        );
        this.progress = null;
        if (failure !== null) {
          this.status = failure === 'Canceled' ? failure : `Failed: ${failure}`;
          return;
        }
        // The library reports completion when MCUboot has refused the image
        // and started the previous one, so the running image is compared
        // with the one sent.
        this.status = 'Checking the running image';
        this.notify();
        const running = await this.updater.readRunning();
        this.deviceVersion = running.version;
        const installed = running.hash.length === image.hash.length && running.hash.every((byte, i) => byte === image.hash[i]);
        this.status = installed
          ? `Updated to ${image.version}`
          : `Failed: the device did not install the image. It is running ${running.version ?? 'an unknown version'}.`;
      } finally {
        this.isRunning = false;
        this.progress = null;
        this.notify();
      }
    });
  }

  cancel(): void {
    this.updater.cancel();
  }

  /** Opens a high privilege session with the selected device. */
  private async open(): Promise<VerdigrisPeripheral> {
    const id = this.selected.id;
    if (this.pairings.pairing(id, 'high') === null) {
      throw new Error('A firmware update needs a high privilege pairing.');
    }
    const security = this.pairings.security(id, 'high');
    const started = Date.now();
    for (;;) {
      let verdigris: VerdigrisPeripheral | null = null;
      try {
        const peripheral = this.scanner.createPeripheral(await this.selected.find());
        verdigris = new VerdigrisPeripheral(peripheral, this.options, security);
        await peripheral.connect();
        if (isThroughputControl(peripheral)) await peripheral.requestHighThroughput();
        return verdigris;
      } catch (e) {
        await verdigris?.close();
        if (!(e instanceof BlueConnectError) || e instanceof VerdigrisError || Date.now() - started > reappearMs) throw e;
        await new Promise((resolve) => setTimeout(resolve, 1000));
      }
    }
  }
}
