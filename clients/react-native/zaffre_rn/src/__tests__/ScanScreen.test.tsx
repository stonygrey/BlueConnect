// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { ProductConstants, type Advertisement, type BleScanner } from '@stonygrey/blueconnect';
import { act, create, type ReactTestInstance, type ReactTestRenderer } from 'react-test-renderer';

import type { SelectedDevice } from '../data/selectedDevice';
import { Observable } from '../state/observable';
import { ScanModel } from '../ui/scanModel';
import { ScanScreen } from '../ui/ScanScreen';

jest.mock('@stonygrey/torann', () => ({ NoiseProtocol: { parse: jest.fn() }, TorannError: class extends Error {} }));

// The icon set loads its font after it is first drawn, which is a change of
// state outside the test's control.
jest.mock('@expo/vector-icons/Ionicons', () => 'Ionicons');

// The signal strength card is drawn from the scan history, which this test
// does not fill.
jest.mock('../ui/RssiCard', () => ({ RssiCard: () => null }));

jest.mock('react-native-safe-area-context', () => ({ useSafeAreaInsets: () => ({ top: 0, bottom: 0, left: 0, right: 0 }) }));

/** The selection: the id that a tap on a row body sets. */
class TestSelection extends Observable {
  id: string | null = null;
  name: string | null = null;

  select(id: string, name: string): void {
    this.id = id;
    this.name = name;
    this.notify();
  }

  refreshModel(): void {}
}

/** The registrations: none. */
class NoRegistrations extends Observable {
  device(): null {
    return null;
  }
}

const mockApp: { scan: ScanModel; selected: TestSelection; registrations: NoRegistrations } = {
  scan: undefined as unknown as ScanModel,
  selected: new TestSelection(),
  registrations: new NoRegistrations(),
};

jest.mock('../state/container', () => ({ useApp: () => mockApp }));

function device(id: string, localName: string): Advertisement {
  return {
    id,
    platformId: id,
    localName,
    isConnectable: true,
    isSecured: false,
    model: 1,
    identityTokens: new Uint8Array(0),
    rssi: { valueDbm: -60, minDbm: -70, maxDbm: -50 },
    timestamp: Date.now(),
    status: 0x20,
    formatVersion: 1,
    packetCount: 10,
    firstSeen: Date.now() - 5_000,
    addressSince: Date.now() - 5_000,
    addressesSeen: 1,
    interval: 105,
    lowTokenMatches: false,
    highTokenMatches: false,
    details: { isLegacy: true },
  };
}

/**
 * `ScanScreen` over a `ScanModel` with two devices: a tap on a row body
 * selects the device without expanding the row, a tap on a row's chevron
 * expands the row without selecting the device, and two rows can be
 * expanded at once.
 */
let screen: ReactTestRenderer;
let opened: string[];

beforeEach(() => {
  mockApp.selected = new TestSelection();
  mockApp.scan = new ScanModel({} as BleScanner, mockApp.selected as unknown as SelectedDevice);
  mockApp.scan.devices = [device('AA:01', `${ProductConstants.deviceName} 7030`), device('AA:02', `${ProductConstants.deviceName} 7031`)];
  opened = [];
  act(() => {
    screen = create(<ScanScreen onSelect={(d) => opened.push(d.id)} onShowAdvertisement={() => {}} />);
  });
});

afterEach(() => {
  act(() => screen.unmount());
});

/** The host views with `testID`, one per row in list order. */
function byTestId(testID: string): ReactTestInstance[] {
  return screen.root.findAll((node) => node.props.testID === testID && typeof node.type === 'string');
}

function press(node: ReactTestInstance): void {
  act(() => node.props.onPress());
}

function pressable(testID: string, index: number): ReactTestInstance {
  return screen.root.findAll((node) => node.props.testID === testID && typeof node.props.onPress === 'function')[index];
}

test('a tap on the row body selects the device and opens its page, and does not expand the row', () => {
  press(pressable('device-row', 0));

  expect(mockApp.selected.id).toBe('AA:01');
  expect(opened).toEqual(['AA:01']);
  expect(mockApp.scan.expanded.size).toBe(0);
  expect(byTestId('advertisement-summary')).toHaveLength(0);
});

test('a tap on the chevron expands and collapses the row, and does not select the device', () => {
  const toggle = () => pressable('advertisement-toggle', 1);
  expect(toggle().props.accessibilityLabel).toBe('Show advertisement');
  expect(toggle().props.accessibilityState).toEqual({ expanded: false });

  press(toggle());

  expect(mockApp.scan.expanded).toEqual(new Set(['AA:02']));
  expect(toggle().props.accessibilityState).toEqual({ expanded: true });
  expect(byTestId('advertisement-summary')).toHaveLength(1);
  expect(mockApp.selected.id).toBeNull();
  expect(opened).toEqual([]);

  press(toggle());
  expect(mockApp.scan.expanded.size).toBe(0);
  expect(byTestId('advertisement-summary')).toHaveLength(0);
});

test('two rows can be expanded at once, and a row body selects without changing them', () => {
  press(pressable('advertisement-toggle', 0));
  press(pressable('advertisement-toggle', 1));
  press(pressable('device-row', 1));

  expect(mockApp.scan.expanded).toEqual(new Set(['AA:01', 'AA:02']));
  expect(byTestId('advertisement-summary')).toHaveLength(2);
  expect(mockApp.selected.id).toBe('AA:02');
});
