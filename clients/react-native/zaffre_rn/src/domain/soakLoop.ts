// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BleTransportError, SecurePeripheral, delay, type BleScanner } from '@stonygrey/blueconnect';

import type { RegistrationRepository } from '../data/registrationRepository';
import type { SelectedDevice } from '../data/selectedDevice';
import { Observable } from '../state/observable';
import { ConnectAverage } from './connectAverage';
import type { DeviceSession } from './deviceSession';
import { McuMgrClient } from './mcuMgrClient';
import { groupOs } from './mcuMgrCommands';
import { NoiseMcuMgrLink } from './noiseMcuMgrLink';
import type { SessionOptions } from './sessionOptions';
import type { SoakResult, SoakSample } from './soakSample';
import type { Toasts } from './toasts';

/**
 * The soak loop of the Soak test page: connect, send MCUmgr's os echo, and
 * close the session, repeatedly, against the selected device. The device runs the
 * `McuMgr` command only in the high tier, so the loop needs the high-tier
 * registration. Each cycle looks the device up again, so the loop continues across
 * address changes. Starting the loop closes the session the user opened on the
 * device's page, because each cycle makes its own connection. JavaScript has no task cancellation, so `stop` raises a flag
 * that the loop checks between cycles. A cycle that is running when Stop is
 * pressed therefore runs to its end, and every counted cycle has a sample.
 */
export class SoakLoop extends Observable {
  isRunning = false;
  deviceName = '';
  tests = 0;
  connectionFailures = 0;
  commandFailures = 0;
  minConnectMs: number | null = null;
  avgConnectMs: number | null = null;
  maxConnectMs: number | null = null;
  started: number | null = null;
  elapsedMs = 0;
  /**
   * The finished cycles of the run, oldest first. The Soak test page draws
   * its graph from them and `soakCsv` writes them to a file. They stay after
   * the run stops, and `start` empties the list. A finished cycle replaces
   * the array with a longer one, so a component can tell by identity that
   * there is a new sample. The list is not capped: a run of a week at one
   * cycle every 4 seconds holds about 150,000 samples.
   */
  samples: readonly SoakSample[] = [];
  private stopRequested = false;
  private run: Promise<void> | null = null;
  private ticker: ReturnType<typeof setInterval> | null = null;
  private connects = ConnectAverage.empty;

  constructor(
    private readonly scanner: BleScanner,
    private readonly options: SessionOptions,
    private readonly registrations: RegistrationRepository,
    private readonly selected: SelectedDevice,
    private readonly deviceSession: DeviceSession,
    private readonly toasts: Toasts
  ) {
    super();
  }

  async start(): Promise<void> {
    if (this.registrations.registration(this.selected.id, 'high') === null) {
      this.toasts.error('The soak test needs the high tier registration.');
      return;
    }
    await this.stop();
    await this.deviceSession.close();
    this.tests = 0;
    this.connectionFailures = 0;
    this.commandFailures = 0;
    this.minConnectMs = null;
    this.avgConnectMs = null;
    this.maxConnectMs = null;
    this.connects = ConnectAverage.empty;
    this.samples = [];
    this.deviceName = this.selected.name ?? '';
    this.started = Date.now();
    this.elapsedMs = 0;
    this.isRunning = true;
    this.stopRequested = false;
    this.ticker = setInterval(() => this.tick(), 1_000);
    this.notify();
    this.run = this.loop();
  }

  async stop(): Promise<void> {
    this.stopRequested = true;
    if (this.ticker !== null) {
      clearInterval(this.ticker);
      this.ticker = null;
    }
    await this.run;
    this.run = null;
    this.isRunning = false;
    this.notify();
  }

  private tick(): void {
    if (this.started !== null) {
      this.elapsedMs = Date.now() - this.started;
      this.notify();
    }
  }

  private async loop(): Promise<void> {
    while (!this.stopRequested) {
      const started = Date.now();
      let connectMs: number | null = null;
      let result: SoakResult = 'passed';
      try {
        const security = this.registrations.security(this.selected.id, 'high');
        const peripheral = this.scanner.createPeripheral(await this.selected.find());
        const secure = new SecurePeripheral(peripheral, this.options.current, security);
        try {
          // The connect time is measured on the monotonic clock, which has
          // fractions of a millisecond and is not changed when the phone
          // corrects its time of day.
          const began = performance.now();
          await peripheral.connect();
          connectMs = performance.now() - began;
          this.recordConnect(connectMs);
          try {
            await this.echo(secure);
          } catch {
            this.commandFailures++;
            result = 'commandFailed';
          }
        } catch {
          this.connectionFailures++;
          result = 'connectionFailed';
        } finally {
          await secure.close();
        }
      } catch {
        this.connectionFailures++;
        result = 'connectionFailed';
      }
      this.samples = [...this.samples, { cycle: this.samples.length + 1, started, connectMs, result }];
      this.tests++;
      this.tick();
      if (this.stopRequested) break;
      const span = this.options.current.maxCycleDelayMs - this.options.current.minCycleDelayMs;
      await delay(this.options.current.minCycleDelayMs + Math.floor(Math.random() * (span + 1)));
    }
    this.isRunning = false;
    this.notify();
  }

  /**
   * Sends MCUmgr's os echo through the cycle's session and compares the reply
   * with the text sent. The echo carries a CBOR text string, so the text is
   * printable ASCII, and its 1536 characters span several segments. The
   * link's held session is the cycle's session, so the link opens no session
   * of its own.
   */
  private async echo(secure: SecurePeripheral): Promise<void> {
    const text = randomText(1536);
    const link = new NoiseMcuMgrLink(
      () => secure,
      () => Promise.reject(new Error("The soak cycle's session is closed."))
    );
    try {
      const reply = await new McuMgrClient(link).write(groupOs, 0, { d: text });
      if (reply.r !== text) {
        throw new BleTransportError('The echoed text does not match the text sent.');
      }
    } finally {
      await link.release();
    }
  }

  private recordConnect(ms: number): void {
    this.minConnectMs = this.minConnectMs === null ? ms : Math.min(this.minConnectMs, ms);
    this.maxConnectMs = this.maxConnectMs === null ? ms : Math.max(this.maxConnectMs, ms);
    this.connects = this.connects.add(ms);
    this.avgConnectMs = this.connects.averageMs;
  }
}

function randomText(count: number): string {
  return String.fromCharCode(...Array.from({ length: count }, () => 0x20 + Math.floor(Math.random() * (0x7f - 0x20))));
}
