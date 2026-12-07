// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { SelectedDevice } from '../data/selectedDevice';
import { Observable } from '../state/observable';
import type { CommandRunner } from './commandRunner';
import type { FirmwareUpdate } from './firmwareUpdate';
import { McuMgrClient, McuMgrError } from './mcuMgrClient';
import { describeMcuMgrError, mcuMgrCommands, servedGroups, type McuMgrCommand, type McuMgrReport } from './mcuMgrCommands';
import type { McuMgrSessions } from './mcuMgrSessions';
import { describe, type Toasts } from './toasts';

/** The commands of one MCUmgr group, under the group's name. */
export interface McuMgrCommandGroup {
  readonly name: string;
  readonly commands: McuMgrCommand[];
}

/**
 * Runs MCUmgr commands against the selected device, one at a time. Each run
 * opens a high privilege session, sends the command's requests, and closes the
 * session.
 */
export class McuMgrRunner extends Observable {
  isReadingGroups = false;
  /** The open command; null before a command page has opened. */
  command: McuMgrCommand | null = null;
  inputs: Record<string, string> = {};
  isRunning = false;
  /** The line under the Run button: a command's text result, or the failure. */
  status = '';
  /** The table a command returned; null when it returned text or failed. */
  table: Extract<McuMgrReport, { columns: unknown }> | null = null;

  /** The groups each device listed, by device id. A null value is a device with no enumeration group. */
  private readonly served = new Map<string, number[] | null>();
  private updateWasRunning = false;

  constructor(
    private readonly sessions: McuMgrSessions,
    private readonly commands: CommandRunner,
    private readonly selected: SelectedDevice,
    update: FirmwareUpdate,
    private readonly toasts: Toasts
  ) {
    super();
    // New firmware may serve different groups, so the lists are dropped when
    // an update ends.
    update.subscribe(() => {
      if (this.updateWasRunning && !update.isRunning) this.served.clear();
      this.updateWasRunning = update.isRunning;
    });
  }

  /**
   * The commands to list for the selected device, by group. A device that has
   * listed its groups shows only the commands of those groups. Every command
   * is shown before the list is read, and for a device that has no enumeration
   * group.
   */
  get groups(): McuMgrCommandGroup[] {
    const served = this.selected.id === null ? null : (this.served.get(this.selected.id) ?? null);
    const groups: McuMgrCommandGroup[] = [];
    for (const command of mcuMgrCommands) {
      if (served !== null && !served.includes(command.groupId)) continue;
      let group = groups.find((g) => g.name === command.group);
      if (group === undefined) groups.push((group = { name: command.group, commands: [] }));
      group.commands.push(command);
    }
    return groups;
  }

  /** Asks the selected device which groups it serves, unless it has already answered. A failure leaves every command listed. */
  async readGroups(): Promise<void> {
    const id = this.selected.id;
    if (id === null || this.selected.registered?.high == null || this.served.has(id)) return;
    await this.commands.exclusive(async () => {
      this.isReadingGroups = true;
      this.notify();
      const link = this.sessions.link();
      try {
        this.served.set(id, await servedGroups(new McuMgrClient(link)));
      } finally {
        await link.release();
        this.isReadingGroups = false;
        this.notify();
      }
    });
  }

  /** Makes the command named `group` and `name` the open command, with empty inputs and no result. */
  open(group: string, name: string): void {
    const command = mcuMgrCommands.find((c) => c.group === group && c.name === name) ?? null;
    if (command === this.command) return;
    this.command = command;
    this.inputs = {};
    this.status = '';
    this.table = null;
    this.notify();
  }

  setInput(name: string, value: string): void {
    this.inputs = { ...this.inputs, [name]: value };
    this.notify();
  }

  /** Runs the open command with `inputs`. An optional input left empty is not passed to the command. */
  async run(): Promise<void> {
    const command = this.command;
    if (command === null) return;
    const inputs: Record<string, string> = {};
    for (const parameter of command.parameters) {
      const value = (this.inputs[parameter.name] ?? '').trim();
      if (value.length > 0) {
        inputs[parameter.name] = value;
      } else if (parameter.optional !== true) {
        this.status = `Enter the ${parameter.name}.`;
        this.table = null;
        this.notify();
        return;
      }
    }
    await this.commands.exclusive(async () => {
      this.isRunning = true;
      this.status = '';
      this.table = null;
      this.notify();
      const link = this.sessions.link();
      try {
        const report = await command.run(new McuMgrClient(link), inputs);
        if ('text' in report) this.status = report.text;
        else this.table = report;
      } catch (e) {
        // The page keeps the failure as its status. It is also shown as a
        // toast, as every failure of the device is.
        this.status = e instanceof McuMgrError ? describeMcuMgrError(e) : describe(e);
        this.toasts.error(this.status);
      } finally {
        await link.release();
        this.isRunning = false;
        this.notify();
      }
    });
  }
}
