// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BlePlxScanner, IoLog } from '@stonygrey/blueconnect';
import { File, Paths } from 'expo-file-system';
import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';

import { SecureCredentialStore } from '../data/credentialStore';
import { StoredLinkLogSettings } from '../data/linkLogSettings';
import { RegistrationRepository, type RegisteredDevice } from '../data/registrationRepository';
import { SelectedDevice } from '../data/selectedDevice';
import { CommandRunner } from '../domain/commandRunner';
import { DeviceActions } from '../domain/deviceActions';
import { DeviceSession } from '../domain/deviceSession';
import { FirmwareUpdate } from '../domain/firmwareUpdate';
import { LinkCapture } from '../domain/linkCapture';
import { McuMgrRunner } from '../domain/mcuMgrRunner';
import { McuMgrSessions } from '../domain/mcuMgrSessions';
import { SessionOptions } from '../domain/sessionOptions';
import { SoakLoop } from '../domain/soakLoop';
import { Toasts } from '../domain/toasts';
import { ScanModel } from '../ui/scanModel';

/** The object graph of the app, built once and handed to the screens through React context. */
export interface AppContainer {
  readonly scanner: BlePlxScanner;
  readonly selected: SelectedDevice;
  readonly registrations: RegistrationRepository;
  readonly toasts: Toasts;
  readonly session: DeviceSession;
  readonly commands: CommandRunner;
  readonly loop: SoakLoop;
  readonly update: FirmwareUpdate;
  readonly mcuMgr: McuMgrRunner;
  readonly linkLog: LinkCapture;
  readonly actions: DeviceActions;
  readonly scan: ScanModel;
}

/** Reads a file from the app's documents directory, or returns null when there is none. */
async function readDocument(name: string): Promise<Uint8Array | null> {
  const file = new File(Paths.document, name);
  return file.exists ? file.bytes() : null;
}

export function createContainer(): AppContainer {
  // The link log is created before the objects that create sessions, and it
  // sets the plaintext flag in the options they read.
  const options = new SessionOptions();
  const store = new SecureCredentialStore();
  const linkLog = new LinkCapture(IoLog.subscribe, options, new StoredLinkLogSettings(store));
  const scanner = new BlePlxScanner(options.current);
  const registrations = new RegistrationRepository(store, scanner, readDocument);
  const selected = new SelectedDevice(scanner, registrations);
  const toasts = new Toasts();
  const session = new DeviceSession(scanner, options, registrations, selected);
  const commands = new CommandRunner(scanner, options, registrations, selected, session, toasts);
  const loop = new SoakLoop(scanner, options, registrations, selected, session, toasts);
  const sessions = new McuMgrSessions(scanner, options, registrations, selected, session);
  const update = new FirmwareUpdate(sessions, commands, toasts);
  const mcuMgr = new McuMgrRunner(sessions, commands, selected, update, toasts);
  // A session that ends because the device disconnected is reported, as a
  // failed command is. The device restarts during a firmware update, and the
  // update card reports that, so no toast is shown then.
  session.onLost = () => {
    if (!update.isRunning) toasts.error('The connection to the device was lost.');
  };
  const actions = new DeviceActions(selected, registrations, commands, loop, toasts);
  const scan = new ScanModel(scanner, selected);
  return { scanner, selected, registrations, toasts, session, commands, loop, update, mcuMgr, linkLog, actions, scan };
}

const AppContext = createContext<AppContainer | null>(null);

/**
 * Builds the container on first render, loads the registrations and the link log
 * settings, and starts the scan. Once the registrations are loaded, the last selected registered device is
 * selected again and handed to `onRestored`, which opens its page.
 */
export function AppProvider({ children, onRestored }: { children: ReactNode; onRestored?: (device: RegisteredDevice | null) => void }) {
  const [container] = useState(createContainer);
  useEffect(() => {
    container.registrations
      .load()
      .then(() => container.selected.restore())
      .then((device) => onRestored?.(device))
      .catch((e: unknown) => container.toasts.error(`Credentials failed to load: ${String(e)}`));
    container.linkLog.load().catch((e: unknown) => container.toasts.error(`The link log settings failed to load: ${String(e)}`));
    container.scan.start();
    return () => container.scan.stop();
    // The effect runs once for the container; `onRestored` is called once.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [container]);
  return <AppContext.Provider value={container}>{children}</AppContext.Provider>;
}

export function useApp(): AppContainer {
  const container = useContext(AppContext);
  if (container === null) {
    throw new Error('useApp must be used inside AppProvider.');
  }
  return container;
}
