// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BlePlxScanner, defaultOptions } from '@stonygrey/blueconnect';
import { File, Paths } from 'expo-file-system';
import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';

import { SecureCredentialStore } from '../data/credentialStore';
import { PairingRepository, type PairedDevice } from '../data/pairingRepository';
import { SelectedDevice } from '../data/selectedDevice';
import { CommandRunner } from '../domain/commandRunner';
import { DeviceActions } from '../domain/deviceActions';
import { FirmwareUpdate } from '../domain/firmwareUpdate';
import { SoakLoop } from '../domain/soakLoop';
import { Toasts } from '../domain/toasts';
import { ScanModel } from '../ui/scanModel';

/** The object graph of the app, built once and handed to the screens through React context. */
export interface AppContainer {
  readonly scanner: BlePlxScanner;
  readonly selected: SelectedDevice;
  readonly pairings: PairingRepository;
  readonly toasts: Toasts;
  readonly commands: CommandRunner;
  readonly loop: SoakLoop;
  readonly update: FirmwareUpdate;
  readonly actions: DeviceActions;
  readonly scan: ScanModel;
}

/** Reads a file from the app's documents directory, or returns null when there is none. */
async function readDocument(name: string): Promise<Uint8Array | null> {
  const file = new File(Paths.document, name);
  return file.exists ? file.bytes() : null;
}

export function createContainer(): AppContainer {
  const scanner = new BlePlxScanner(defaultOptions);
  const pairings = new PairingRepository(new SecureCredentialStore(), scanner, readDocument);
  const selected = new SelectedDevice(scanner, pairings);
  const toasts = new Toasts();
  const commands = new CommandRunner(scanner, defaultOptions, pairings, selected, toasts);
  const loop = new SoakLoop(scanner, defaultOptions, pairings, selected);
  const update = new FirmwareUpdate(scanner, defaultOptions, pairings, selected, commands);
  const actions = new DeviceActions(selected, pairings, commands, loop, toasts);
  const scan = new ScanModel(scanner, selected);
  return { scanner, selected, pairings, toasts, commands, loop, update, actions, scan };
}

const AppContext = createContext<AppContainer | null>(null);

/**
 * Builds the container on first render, loads the pairings, and starts the
 * scan. Once the pairings are loaded, the last selected paired device is
 * selected again and handed to `onRestored`, which opens its command tab.
 */
export function AppProvider({ children, onRestored }: { children: ReactNode; onRestored?: (device: PairedDevice | null) => void }) {
  const [container] = useState(createContainer);
  useEffect(() => {
    container.pairings
      .load()
      .then(() => container.selected.restore())
      .then((device) => onRestored?.(device))
      .catch((e: unknown) => container.toasts.error(`Credentials failed to load: ${String(e)}`));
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
