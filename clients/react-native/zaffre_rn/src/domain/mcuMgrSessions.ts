// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import {
  BlueConnectError,
  CommandError,
  SecurePeripheral,
  isThroughputControl,
  type BleScanner,
} from '@stonygrey/blueconnect';

import type { RegistrationRepository } from '../data/registrationRepository';
import type { SelectedDevice } from '../data/selectedDevice';
import type { DeviceSession } from './deviceSession';
import { NoiseMcuMgrLink } from './noiseMcuMgrLink';
import type { SessionOptions } from './sessionOptions';

/**
 * Makes the links that carry MCUmgr frames to the selected device. Every frame
 * goes through a high privilege Noise session, because the device runs MCUmgr
 * commands for no other session. A link uses the session the user opened on
 * the device's page while that session is open.
 */
export class McuMgrSessions {
  constructor(
    private readonly scanner: BleScanner,
    private readonly options: SessionOptions,
    private readonly registrations: RegistrationRepository,
    private readonly selected: SelectedDevice,
    private readonly deviceSession: DeviceSession
  ) {}

  /**
   * A link that opens its session when the first frame is sent. A device that
   * is not found is looked for again until `reappearMs` has passed. A firmware
   * update gives the time a device takes to exchange its image slots and
   * advertise again. A single command gives none.
   */
  link(reappearMs = 0): NoiseMcuMgrLink {
    return new NoiseMcuMgrLink(
      () => this.held(),
      () => this.open(reappearMs)
    );
  }

  /**
   * The session the user opened with the selected device; null when there is
   * none. A low privilege session is an error, because the device accepts one
   * connection, so the link cannot open its own.
   */
  private held(): SecurePeripheral | null {
    const open = this.deviceSession.peripheral(this.selected.id);
    if (open === null) return null;
    if (this.deviceSession.tier !== 'high') {
      throw new Error('The open session is low privilege. Disconnect, and MCUmgr opens a high privilege session.');
    }
    return open;
  }

  private async open(reappearMs: number): Promise<SecurePeripheral> {
    const id = this.selected.id;
    if (this.registrations.registration(id, 'high') === null) {
      throw new Error('MCUmgr needs a high privilege registration with the device.');
    }
    const security = this.registrations.security(id, 'high');
    const started = Date.now();
    for (;;) {
      let secure: SecurePeripheral | null = null;
      try {
        const peripheral = this.scanner.createPeripheral(await this.selected.find());
        secure = new SecurePeripheral(peripheral, this.options.current, security);
        await peripheral.connect();
        if (isThroughputControl(peripheral)) await peripheral.requestHighThroughput();
        return secure;
      } catch (e) {
        await secure?.close();
        if (!(e instanceof BlueConnectError) || e instanceof CommandError || Date.now() - started > reappearMs) throw e;
        await new Promise((resolve) => setTimeout(resolve, 1000));
      }
    }
  }
}
