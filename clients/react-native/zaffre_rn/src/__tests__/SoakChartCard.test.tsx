// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { Modal } from 'react-native';
import { Text as SvgText } from 'react-native-svg';
import { act, create, type ReactTestRenderer } from 'react-test-renderer';

import type { SoakSample } from '../domain/soakSample';
import { Toasts } from '../domain/toasts';
import { Observable } from '../state/observable';
import { DrawingView } from '../ui/DrawingView';
import { SoakChartCard } from '../ui/SoakChartCard';
import { Body, Caption } from '../ui/widgets';
import { run, runStart } from './soakRun';

/** The members of `SoakLoop` that the card reads, set by a test. */
class Loop extends Observable {
  samples: readonly SoakSample[] = [];
  started: number | null = null;
  deviceName = 'Device 7030';

  /** A run that started at `started` and has `samples`. */
  publish(started: number, samples: readonly SoakSample[]): void {
    this.started = started;
    this.samples = samples;
    this.notify();
  }
}

/** What `useApp` returns to the card: the two members the card reads. */
const mockApp = { loop: new Loop(), toasts: new Toasts() };

jest.mock('../state/container', () => ({ useApp: () => mockApp }));

// The icon set loads its font after it is first drawn, which is a change of
// state outside the test's control.
jest.mock('@expo/vector-icons/Ionicons', () => 'Ionicons');

/** The files the card wrote, by name, and the calls it made to the share sheet. */
const mockFiles = new Map<string, string>();
const mockShare = jest.fn(async (_uri: string, _options: { mimeType: string }) => {});

jest.mock('expo-file-system', () => ({
  Paths: { cache: 'cache' },
  Directory: class {
    exists = false;
    create() {}
    delete() {}
  },
  File: class {
    uri: string;
    constructor(_folder: unknown, mockName: string) {
      this.uri = `file:///cache/soak/${mockName}`;
    }
    create() {}
    write(text: string) {
      mockFiles.set(this.uri.slice('file:///cache/soak/'.length), text);
    }
  },
}));

jest.mock('expo-sharing', () => ({ shareAsync: (uri: string, options: { mimeType: string }) => mockShare(uri, options) }));

let card: ReactTestRenderer;

beforeEach(() => {
  mockApp.loop = new Loop();
  mockFiles.clear();
  mockShare.mockClear();
  act(() => {
    card = create(<SoakChartCard />);
  });
});

afterEach(() => {
  act(() => card.unmount());
});

/** The outermost element with `testID`, which is the one that has the props the card set. */
function pressable(testID: string) {
  return card.root.findAll((node) => node.props.testID === testID)[0];
}

/** The tap area laid over the graph, or undefined when the view has none. */
function tapArea() {
  return card.root.findAll((node) => node.props.importantForAccessibility === 'no' && typeof node.props.onLayout === 'function')[0];
}

function caption(): string {
  return card.root.findAllByType(Caption).find((node) => node.props.testID === 'soak-caption')!.props.children;
}

function drawn(): string[] {
  return card.root.findAllByType(SvgText).map((node) => node.props.children);
}

/** Taps the graph `x` points from the left edge of a tap area 272 points wide, which is one point for each unit of the plot. */
function tap(x: number): void {
  const area = tapArea();
  act(() => area.props.onLayout({ nativeEvent: { layout: { width: 272 } } }));
  act(() => area.props.onPress({ nativeEvent: { locationX: x } }));
}

test('with no sample the card has a line of text in place of the graph, and Share is disabled', () => {
  expect(card.root.findAllByType(Body).find((node) => node.props.testID === 'soak-empty')!.props.children).toBe('No cycle has finished.');
  expect(card.root.findAllByType(DrawingView)).toHaveLength(0);
  expect(pressable('soak-share').props.disabled).toBe(true);
  expect(caption()).toBe('Milliseconds, for each cycle of the run');
});

test('the graph has the summary of the run as its label', () => {
  act(() => mockApp.loop.publish(runStart, run(500, null, 812)));

  const graph = card.root.findByType(DrawingView);
  expect(graph.props.testID).toBe('soak-chart');
  expect(graph.props.label).toBe('3 cycles, connect time 500 to 812 ms, 1 connection failure, 0 command failures');
  expect(pressable('soak-share').props.disabled).toBe(false);
});

test('a tap selects the column under it, a second tap clears it, and a new run clears it', () => {
  // Four columns, each 68 points wide.
  act(() => mockApp.loop.publish(runStart, run(500, 600, 700, 800)));

  tap(70);
  expect(drawn()).toEqual(expect.arrayContaining(['Cycle 2 at 21:02:45', '600 ms']));

  tap(271);
  expect(drawn()).toEqual(expect.arrayContaining(['Cycle 4 at 21:02:53', '800 ms']));
  expect(drawn()).not.toContain('Cycle 2 at 21:02:45');

  tap(210);
  expect(drawn().some((text) => text.startsWith('Cycle '))).toBe(false);

  tap(0);
  expect(drawn()).toContain('Cycle 1 at 21:02:41');
  act(() => mockApp.loop.publish(runStart + 60_000, []));
  act(() => mockApp.loop.publish(runStart + 60_000, run(500)));
  expect(drawn().some((text) => text.startsWith('Cycle '))).toBe(false);
});

test('the distribution view has its own caption and note, and takes no taps', () => {
  act(() => mockApp.loop.publish(runStart, run(601, 650, 700, null)));

  act(() => pressable('soak-view-distribution').props.onPress());

  expect(caption()).toBe('Number of cycles in each 10 ms band');
  expect(card.root.findAllByType(Caption).find((node) => node.props.testID === 'soak-note')!.props.children).toBe(
    '3 of 4 cycles. A cycle that failed before it connected has no connect time.'
  );
  expect(tapArea()).toBeUndefined();
  expect(pressable('soak-view-distribution').props.accessibilityState).toEqual({ selected: true });
});

test('Share data writes the CSV file of the run and gives it to the share sheet', async () => {
  act(() => mockApp.loop.publish(runStart, run(500, null)));

  act(() => pressable('soak-share').props.onPress());
  act(() => pressable('soak-share-data').props.onPress());
  // The test runs as iOS, where the share waits for the menu to be dismissed.
  await act(async () => card.root.findByType(Modal).props.onDismiss());

  expect(mockFiles.get('zaffre-soak-20261201-210241.csv')?.split('\n')[0]).toBe('cycle,started,connect_ms,result');
  expect(mockFiles.get('zaffre-soak-20261201-210241.csv')?.split('\n')).toHaveLength(4);
  expect(mockShare).toHaveBeenCalledWith('file:///cache/soak/zaffre-soak-20261201-210241.csv', expect.objectContaining({ mimeType: 'text/csv' }));
});

test('Share image writes the SVG file of the view that is showing, without the selection', async () => {
  act(() => mockApp.loop.publish(runStart, run(601, 650, 700)));
  tap(0);
  act(() => pressable('soak-view-distribution').props.onPress());

  act(() => pressable('soak-share').props.onPress());
  act(() => pressable('soak-share-image').props.onPress());
  await act(async () => card.root.findByType(Modal).props.onDismiss());

  const file = mockFiles.get('zaffre-soak-20261201-210241.svg')!;
  expect(file).toContain('>Device 7030, started 2026-12-01 21:02:41<');
  expect(file).toContain('>Number of cycles in each 10 ms band<');
  expect(mockShare).toHaveBeenCalledWith('file:///cache/soak/zaffre-soak-20261201-210241.svg', expect.objectContaining({ mimeType: 'image/svg+xml' }));
});
