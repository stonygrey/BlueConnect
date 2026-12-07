// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { SelectedDevice } from '../data/selectedDevice';
import type { RegistrationRepository, Tier } from '../data/registrationRepository';
import { getAdvertisingInterval, getTemperature, setAdvertisingInterval } from './applicationCommands';
import type { CommandRunner } from './commandRunner';
import type { SoakLoop } from './soakLoop';
import type { Toasts } from './toasts';

/**
 * The actions behind the Security and Commands pages, on the selected device:
 * registration and the per-tier commands, with the toasts for their results. The
 * screens hold the text inputs; this class holds no view state.
 */
export class DeviceActions {
  constructor(
    private readonly selected: SelectedDevice,
    private readonly registrations: RegistrationRepository,
    private readonly commands: CommandRunner,
    private readonly loop: SoakLoop,
    private readonly toasts: Toasts
  ) {}

  /** Commands and registration are allowed when a device is selected, the credentials are loaded, nothing else is running, and the loop is stopped. */
  get canRun(): boolean {
    return this.selected.id !== null && this.canScan;
  }

  /** A QR can be scanned with no device selected, because an SGNK1 credential names its device. */
  get canScan(): boolean {
    return this.registrations.isLoaded && !this.commands.isBusy && !this.loop.isRunning;
  }

  register(tier: Tier): Promise<void> {
    return this.commands.register(tier);
  }

  unregister(tier: Tier): Promise<void> {
    return this.commands.unregister(tier);
  }

  /** A scanned SGNK1 or SGNE1 payload for the tier's card. */
  provision(tier: Tier, text: string): Promise<void> {
    return this.commands.provision(tier, text);
  }

  async readTemperature(tier: Tier): Promise<void> {
    const celsius = await this.commands.run(tier, (v) => getTemperature(v));
    // The sensor's step is 0.25 °C, which two decimal places show.
    if (celsius !== null) this.toasts.info(`Temperature ${celsius.toFixed(2)} °C`);
  }

  /** The interval the device returned, for the page's input, or null when the command failed. */
  async readInterval(tier: Tier): Promise<number | null> {
    const interval = await this.commands.run(tier, (v) => getAdvertisingInterval(v));
    if (interval !== null) this.toasts.info(`Advertising interval ${interval} ms`);
    return interval;
  }

  /**
   * The interval the device stored, for the page's input, or null when it was
   * not written. The device holds the limits and refuses a value outside them.
   * Only text that is not a whole number is refused here, because it cannot be
   * sent.
   */
  async writeInterval(tier: Tier, input: string): Promise<number | null> {
    const text = input.trim();
    const milliseconds = Number(text);
    if (!/^[0-9]+$/.test(text) || milliseconds > 0xffffffff) {
      this.toasts.error('The advertising interval must be a whole number of milliseconds.');
      return null;
    }
    const interval = await this.commands.run(tier, (v) => setAdvertisingInterval(v, milliseconds));
    if (interval !== null) this.toasts.info(`Advertising interval is now ${interval} ms`);
    return interval;
  }
}
