// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { IoLog, type IoLine } from '@stonygrey/blueconnect';
import { Switch } from 'react-native';
import { act, create, type ReactTestRenderer } from 'react-test-renderer';

import type { LinkLogSettings } from '../data/linkLogSettings';
import { LinkCapture } from '../domain/linkCapture';
import { SessionOptions } from '../domain/sessionOptions';
import { Toasts } from '../domain/toasts';
import { LinkLogCard } from '../ui/LinkLogCard';
import { Body, Button } from '../ui/widgets';

jest.mock('@stonygrey/torann', () => ({ NoiseProtocol: { parse: jest.fn() }, TorannError: class extends Error {} }));

/** What `useApp` returns to the card: the two members the card reads. */
const mockApp: { linkLog: LinkCapture | null; toasts: Toasts } = { linkLog: null, toasts: new Toasts() };

jest.mock('../state/container', () => ({ useApp: () => mockApp }));

// The icon set loads its font after it is first drawn, which is a change of
// state outside the test's control.
jest.mock('@expo/vector-icons/Ionicons', () => 'Ionicons');

/**
 * `LinkLogCard` over a `LinkCapture` that a test feeds. Export is not
 * pressed, because the share sheet is a native module.
 */
const settings: LinkLogSettings = {
  enabled: async () => null,
  setEnabled: async () => {},
  capacity: async () => null,
  setCapacity: async () => {},
};

let listener: ((line: IoLine) => void) | null = null;
let capture: LinkCapture;
let card: ReactTestRenderer;

beforeEach(() => {
  jest.useFakeTimers();
  listener = null;
  capture = new LinkCapture(
    (added) => {
      listener = added;
      return () => {
        listener = null;
      };
    },
    new SessionOptions(),
    settings
  );
  mockApp.linkLog = capture;
  act(() => {
    card = create(<LinkLogCard />);
  });
});

afterEach(() => {
  act(() => card.unmount());
  capture.dispose();
  jest.useRealTimers();
});

/** Logs `count` lines of 4,078 bytes and waits for the notification. */
function log(count: number): void {
  act(() => {
    for (let i = 0; i < count; i++) listener?.({ time: new Date(), text: IoLog.message('write', 0x02, new Uint8Array(2000)) });
    jest.advanceTimersByTime(LinkCapture.refreshMs);
  });
}

function button(testID: string) {
  return card.root.findAllByType(Button).find((node) => node.props.testID === testID)!;
}

function usage(): string {
  return card.root.findAllByType(Body).find((node) => node.props.testID === 'link-log-usage')!.props.children;
}

/** The rows of the size list while it is open, and whether each is the selected one. */
function sizes(): Record<string, boolean> {
  return Object.fromEntries(
    card.root
      .findAll((node) => String(node.props.testID).startsWith('link-log-size-') && typeof node.props.onPress === 'function')
      .map((node) => [node.findByType(Body).props.children, node.props.accessibilityState.selected])
  );
}

function size(megabytes: number) {
  return card.root.findAll((node) => node.props.testID === `link-log-size-${megabytes}` && typeof node.props.onPress === 'function')[0];
}

test('an empty log shows On and 8 MB, and Export and Clear are disabled', () => {
  expect(card.root.findByType(Switch).props.value).toBe(true);
  expect(usage()).toBe('0 KB of 8 MB used, 0 lines');
  expect(button('link-log-size').props.label).toBe('Size: 8 MB');
  expect(sizes()).toEqual({});
  expect(button('link-log-export').props.disabled).toBe(true);
  expect(button('link-log-clear').props.disabled).toBe(true);
  const text = JSON.stringify(card.toJSON());
  expect(text).toContain('Link log');
  expect(text).toContain('"On"');
  expect(text).toContain('Keeps the most recent traffic of every device, with requests and responses decrypted.');
});

test('a line enables Export and Clear, and Clear empties the log', () => {
  log(3);

  expect(usage()).toBe('12 KB of 8 MB used, 3 lines');
  expect(button('link-log-export').props.disabled).toBe(false);
  expect(button('link-log-clear').props.disabled).toBe(false);

  act(() => button('link-log-clear').props.onPress());

  expect(capture.lineCount).toBe(0);
  expect(usage()).toBe('0 KB of 8 MB used, 0 lines');
  expect(button('link-log-export').props.disabled).toBe(true);
  expect(button('link-log-clear').props.disabled).toBe(true);
});

test('the switch turns the capture off, and no line is added while it is off', () => {
  log(1);

  act(() => card.root.findByType(Switch).props.onValueChange(false));

  expect(capture.isEnabled).toBe(false);
  expect(card.root.findByType(Switch).props.value).toBe(false);
  expect(JSON.stringify(card.toJSON())).toContain('"Off"');
  expect(JSON.stringify(card.toJSON())).not.toContain('"On"');
  expect(listener).toBeNull();
  expect(usage()).toBe('4 KB of 8 MB used, 1 line');
  expect(button('link-log-export').props.disabled).toBe(false);
});

test('the Size button opens the list of capacities, and a row sets the capacity and closes the list', () => {
  act(() => button('link-log-size').props.onPress());

  expect(sizes()).toEqual({ '2 MB': false, '4 MB': false, '8 MB': true, '16 MB': false, '32 MB': false });

  act(() => size(2).props.onPress());

  expect(capture.capacity).toBe(2 * 1024 * 1024);
  expect(usage()).toBe('0 KB of 2 MB used, 0 lines');
  expect(button('link-log-size').props.label).toBe('Size: 2 MB');
  expect(sizes()).toEqual({});
});
