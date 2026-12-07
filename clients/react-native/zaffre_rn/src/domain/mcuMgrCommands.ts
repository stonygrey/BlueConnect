// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { McuMgrError, isMap, type McuMgrClient, type McuMgrMap } from './mcuMgrClient';

/** One value a command takes. The command page shows a field for it. */
export interface McuMgrParameter {
  readonly name: string;
  readonly description: string;
  readonly optional?: boolean;
}

/** What a command returned: a line of text or a table. */
export type McuMgrReport = { readonly text: string } | { readonly columns: readonly string[]; readonly rows: readonly string[][] };

/**
 * One MCUmgr command a user can run against the device. `groupId` is the
 * MCUmgr group number, which is compared with the groups the device lists.
 */
export interface McuMgrCommand {
  readonly groupId: number;
  readonly group: string;
  readonly name: string;
  readonly description: string;
  readonly parameters: readonly McuMgrParameter[];
  run(client: McuMgrClient, inputs: Readonly<Record<string, string>>): Promise<McuMgrReport>;
}

export const groupOs = 0;
const groupImage = 1;
const groupEnumeration = 10;
const notSupported = 8;

const hash: McuMgrParameter = { name: 'hash', description: "The image's hash in hexadecimal, as the image list prints it." };

function command(
  groupId: number,
  group: string,
  name: string,
  description: string,
  run: McuMgrCommand['run'],
  parameters: readonly McuMgrParameter[] = []
): McuMgrCommand {
  return { groupId, group, name, description, parameters, run };
}

/**
 * The MCUmgr commands the app can run: the OS and image groups, and the list
 * of groups from the enumeration group. The firmware serves no other group.
 *
 * The command numbers and the names in each request and reply are those of
 * Zephyr's handlers in `subsys/mgmt/mcumgr/grp`.
 */
export const mcuMgrCommands: readonly McuMgrCommand[] = [
  command(
    groupOs,
    'os',
    'echo',
    'Sends text and shows what the device returns.',
    async (c, a) => ({ text: text((await c.write(groupOs, 0, { d: a.text })).r) }),
    [{ name: 'text', description: 'The text to send.' }]
  ),
  command(groupOs, 'os', 'info', 'Shows the kernel, the board, the bootloader, and the MCUmgr buffers.', information),
  command(groupOs, 'os', 'tasks', "Lists the device's threads.", async (c) => ({
    columns: ['Thread', 'Priority', 'State', 'Stack used', 'Stack size'],
    rows: entries((await c.read(groupOs, 2)).tasks).map(([name, t]) => [name, text(t.prio), text(t.state), text(t.stkuse), text(t.stksiz)]),
  })),
  command(groupOs, 'os', 'memory', "Lists the device's heaps.", async (c) => ({
    // Zephyr returns the heaps in a map named "tasks". Each heap is named by
    // its index. The block size is 1 byte, and Zephyr leaves it out unless it
    // was built to send it.
    columns: ['Heap', 'Bytes', 'Free', 'Least free'],
    rows: entries((await c.read(groupOs, 3)).tasks).map(([name, heap]) => {
      const size = typeof heap.blksiz === 'number' ? heap.blksiz : 1;
      return [name, ...[heap.nblks, heap.nfree, heap.min].map((blocks) => (typeof blocks === 'number' ? String(blocks * size) : ''))];
    }),
  })),
  command(groupOs, 'os', 'time', "Shows the device's date and time.", async (c) => ({ text: text((await c.read(groupOs, 4)).datetime) })),
  command(groupOs, 'os', 'set-time', "Sets the device's date and time to this phone's.", async (c) => {
    // Zephyr reads the local date and time, and has no field for a zone.
    const now = new Date();
    const two = (value: number) => String(value).padStart(2, '0');
    const datetime = `${now.getFullYear()}-${two(now.getMonth() + 1)}-${two(now.getDate())}T${two(now.getHours())}:${two(now.getMinutes())}:${two(now.getSeconds())}`;
    await c.write(groupOs, 4, { datetime });
    return { text: 'The time is set.' };
  }),
  command(groupOs, 'os', 'reset', 'Resets the device.', async (c) => {
    await c.write(groupOs, 5);
    return { text: 'The device acknowledged the reset.' };
  }),
  command(groupImage, 'image', 'list', "Lists the images in the device's slots.", async (c) => slots(await c.read(groupImage, 0))),
  command(
    groupImage,
    'image',
    'test',
    'Marks an image to be started once, on trial, at the next reset.',
    async (c, a) => slots(await c.write(groupImage, 0, { hash: bytes(a.hash), confirm: false })),
    [hash]
  ),
  command(
    groupImage,
    'image',
    'confirm',
    'Confirms an image, so that MCUboot keeps it. With no hash, the running image is confirmed.',
    async (c, a) => slots(await c.write(groupImage, 0, a.hash === undefined ? { confirm: true } : { hash: bytes(a.hash), confirm: true })),
    [{ ...hash, optional: true }]
  ),
  command(groupImage, 'image', 'erase', 'Erases the slot an upload goes to.', async (c) => {
    await c.write(groupImage, 5);
    return { text: 'The slot is erased.' };
  }),
  command(groupImage, 'image', 'slots', 'Shows the size of each slot.', async (c) => ({
    columns: ['Image', 'Slot', 'Bytes'],
    rows: maps((await c.read(groupImage, 6)).images).flatMap((image) => maps(image.slots).map((slot) => [text(image.image), text(slot.slot), text(slot.size)])),
  })),
  command(groupEnumeration, 'device', 'groups', 'Lists the command groups the device has.', async (c) => ({
    columns: ['Group', 'Name'],
    rows: (await groups(c)).map((id) => [String(id), groupName(id)]),
  })),
];

/** The numbers of the groups the device serves, or null when the device has no enumeration group to ask. */
export async function servedGroups(client: McuMgrClient): Promise<number[] | null> {
  try {
    return await groups(client);
  } catch (e) {
    if (e instanceof McuMgrError && e.group === null && e.code === notSupported) return null;
    throw e;
  }
}

/**
 * The sentence shown for an error the device returned. MCUmgr's general codes
 * are the values of `enum mcumgr_err_t` in Zephyr's
 * `mgmt/mcumgr/mgmt/mgmt_defines.h`.
 */
export function describeMcuMgrError(error: McuMgrError): string {
  if (error.group !== null) return `The device's ${groupName(error.group)} group returned its error ${error.code}.`;
  const sentences: Record<number, string> = {
    1: 'The device reported an error and gave no reason.',
    2: 'The device does not have the memory to run this command.',
    3: 'The device refused a value that was sent to it.',
    4: 'The device gave up waiting while it ran this command.',
    5: 'The device has nothing with that name.',
    6: 'The device is not in a state to run this command.',
    7: "The reply does not fit in the device's MCUmgr buffer.",
    [notSupported]: "The device's firmware does not serve this command.",
    9: 'The device received a request that was damaged.',
    10: 'The device is busy with another request.',
    11: 'The device refused access.',
    12: "The device's MCUmgr protocol is older than this app's.",
    13: "The device's MCUmgr protocol is newer than this app's.",
  };
  return sentences[error.code] ?? `The device returned MCUmgr error ${error.code}.`;
}

async function information(client: McuMgrClient): Promise<McuMgrReport> {
  const rows = [['System', text((await client.read(groupOs, 7, { format: 'a' })).output)]];
  // A device may have been built without either of these commands.
  try {
    const name = (await client.read(groupOs, 8)).bootloader;
    const mode = await client.read(groupOs, 8, { query: 'mode' });
    rows.push(['Bootloader', `${text(name)}, mode ${text(mode.mode)}, downgrade prevention ${mode['no-downgrade'] === true ? 'on' : 'off'}`]);
  } catch (e) {
    if (!(e instanceof McuMgrError)) throw e;
  }
  try {
    const parameters = await client.read(groupOs, 6);
    rows.push(['MCUmgr buffers', `${text(parameters.buf_count)} of ${text(parameters.buf_size)} bytes`]);
  } catch (e) {
    if (!(e instanceof McuMgrError)) throw e;
  }
  return { columns: ['Item', 'Value'], rows };
}

function slots(reply: McuMgrMap): McuMgrReport {
  return {
    columns: ['Image', 'Slot', 'Version', 'State', 'Hash'],
    rows: maps(reply.images).map((slot) => [
      // Zephyr leaves the image number out when the device has one image.
      text(slot.image ?? 0),
      text(slot.slot),
      text(slot.version),
      [slot.active === true ? 'running' : '', slot.confirmed === true ? 'confirmed' : '', slot.pending === true ? 'pending' : '', slot.permanent === true ? 'permanent' : '']
        .filter((state) => state.length > 0)
        .join(', '),
      slot.hash instanceof Uint8Array ? Array.from(slot.hash, (byte) => byte.toString(16).padStart(2, '0')).join('') : '',
    ]),
  };
}

/** The enumeration group's list command, which returns the number of every group the device serves. */
async function groups(client: McuMgrClient): Promise<number[]> {
  const list = (await client.read(groupEnumeration, 1)).groups;
  return Array.isArray(list) ? list.filter((id): id is number => typeof id === 'number') : [];
}

function groupName(id: number): string {
  const names: Record<number, string> = { 0: 'os', 1: 'image', 2: 'stat', 3: 'settings', 8: 'fs', 9: 'shell', [groupEnumeration]: 'enumeration', 63: 'zephyr' };
  return names[id] ?? `group ${id}`;
}

function text(value: unknown): string {
  return value === undefined || value === null ? '' : String(value);
}

function maps(value: unknown): McuMgrMap[] {
  return Array.isArray(value) ? value.filter(isMap) : [];
}

function entries(value: unknown): [string, McuMgrMap][] {
  return isMap(value) ? Object.entries(value).filter((entry): entry is [string, McuMgrMap] => isMap(entry[1])) : [];
}

function bytes(hex: string): Uint8Array {
  const digits = hex.replaceAll(' ', '');
  if (digits.length % 2 !== 0 || !/^[0-9a-fA-F]*$/.test(digits)) throw new Error('The hash is not hexadecimal.');
  return Uint8Array.from({ length: digits.length / 2 }, (_, i) => parseInt(digits.slice(i * 2, i * 2 + 2), 16));
}
