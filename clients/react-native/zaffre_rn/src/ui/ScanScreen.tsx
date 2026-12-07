// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Ionicons from '@expo/vector-icons/Ionicons';
import Constants from 'expo-constants';
import { ProductConstants, type Advertisement } from '@stonygrey/blueconnect';
import { ActivityIndicator, FlatList, Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { modelName, modelTitle } from '../domain/deviceModels';
import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import type { AdvertisementView } from './AdvertisementScreen';
import { RssiCard } from './RssiCard';
import { AdvertisementSummary } from './AdvertisementSummary';
import { usePalette } from './theme';
import { Body, Caption, Card } from './widgets';

/**
 * The device list: the devices that are advertising, each with its name, id,
 * the tiers in which the device has this app's key pinned, and RSSI. A registered device shows as the bare device name unless it is in registration mode.
 * Tapping a row selects the device and calls `onSelect`, which opens the
 * device's page. `RssiCard` is above the list while the list has a device.
 *
 * A row is two buttons side by side. The first is the marker, which gives
 * the device's line in the signal strength graph a colour and shows that
 * colour: an outlined ring for a grey line, a filled disc for a coloured one.
 * The second is the rest of the row, which opens the device. They are
 * siblings so that a tap on the marker does not open the device, and so that
 * a screen reader reaches each of them.
 *
 * A third button, the chevron at the end of the row, expands and collapses
 * the row's `AdvertisementSummary`. It does not select the device, and the
 * row body does not expand the row. Any number of rows can be expanded;
 * `ScanModel.expanded` holds them by device id. React Native has no
 * disclosure component, so the chevron is a `Pressable` with the button role
 * and the expanded accessibility state. The summary's Raw and All fields
 * buttons call `onShowAdvertisement` with the row's device.
 */
export function ScanScreen({
  onSelect,
  onShowAdvertisement,
}: {
  onSelect: (device: Advertisement) => void;
  onShowAdvertisement: (device: Advertisement, view: AdvertisementView) => void;
}) {
  const app = useApp();
  useObservable(app.scan);
  useObservable(app.selected);
  useObservable(app.registrations);
  const palette = usePalette();
  const insets = useSafeAreaInsets();
  const { devices, scanFailure, colours, expanded } = app.scan;
  return (
    <View style={[styles.screen, { backgroundColor: palette.background }]}>
      {devices.length === 0 ? (
        <View style={styles.empty}>
          {scanFailure !== null ? (
            <Body color={palette.error}>{scanFailure}</Body>
          ) : (
            <>
              <ActivityIndicator color={palette.primary} />
              <Body>Scanning for {ProductConstants.deviceName} devices…</Body>
            </>
          )}
        </View>
      ) : (
        <>
        <RssiCard />
        <FlatList
          data={devices}
          extraData={[colours, expanded, app.selected.id]}
          keyExtractor={(device) => device.id}
          style={styles.devices}
          contentContainerStyle={styles.list}
          renderItem={({ item }) => {
            // A tier is marked when the device's advertised token for that
            // slot verifies under this app's token key, which the scanner
            // reports as `lowTokenMatches` and `highTokenMatches`. Only a
            // device that has this app's key pinned in the slot can produce
            // the token. The registration stored in the app is not consulted, so a
            // slot that was cleared or taken by another client is not marked.
            const low = item.lowTokenMatches;
            const high = item.highTokenMatches;
            const mark = low && high ? 'registered: low + high' : low ? 'registered: low' : high ? 'registered: high' : null;
            const title = modelTitle(item.localName, item.model, app.registrations.device(item.id)?.name ?? null);
            // A row whose title does not have the kit's name shows it before the id.
            const kit = title === item.localName ? modelName(item.model) : null;
            const slot = colours.slotOf(item.id);
            const selected = item.id === app.selected.id;
            const open = expanded.has(item.id);
            return (
            <Card style={styles.card}>
              <View style={styles.row}>
              <Pressable
                accessibilityRole="togglebutton"
                accessibilityLabel={`Colour the line of ${title}`}
                accessibilityState={{ checked: slot !== null }}
                testID="rssi-marker"
                onPress={() => app.scan.toggleColour(item.id)}
                style={styles.marker}
              >
                <View
                  style={[
                    styles.ring,
                    { borderColor: slot === null ? palette.muted : palette.series[slot] },
                    slot === null ? null : { backgroundColor: palette.series[slot] },
                  ]}
                />
              </Pressable>
              <Pressable
                accessibilityRole="button"
                accessibilityLabel={[title, kit, item.id, mark].filter(Boolean).join(', ')}
                testID="device-row"
                style={styles.rowBody}
                onPress={() => {
                  app.scan.select(item);
                  onSelect(item);
                }}
              >
                <Body>{title}</Body>
                <View style={styles.secondLine}>
                  <Caption style={styles.id}>{[kit, item.id].filter(Boolean).join(', ')}</Caption>
                  {high ? <Ionicons name="arrow-up" size={16} color={palette.success} /> : null}
                  {low ? <Ionicons name="arrow-down" size={16} color={palette.success} /> : null}
                  {item.isConnectable ? null : <Caption color={palette.warning}> not connectable</Caption>}
                  <Text style={[styles.rssi, { color: palette.text }]}>{item.rssi.valueDbm} dBm</Text>
                </View>
              </Pressable>
              {selected ? (
                <View style={styles.check} accessibilityLabel="selected">
                  <Ionicons name="checkmark" size={20} color={palette.primary} />
                </View>
              ) : null}
              <Pressable
                accessibilityRole="button"
                accessibilityLabel="Show advertisement"
                accessibilityState={{ expanded: open }}
                testID="advertisement-toggle"
                onPress={() => app.scan.toggleExpanded(item.id)}
                style={styles.toggle}
              >
                <Ionicons name={open ? 'chevron-up' : 'chevron-down'} size={22} color={palette.muted} />
              </Pressable>
              </View>
              {open ? (
                <AdvertisementSummary
                  advertisement={item}
                  onRaw={() => onShowAdvertisement(item, 'raw')}
                  onAllFields={() => onShowAdvertisement(item, 'decoded')}
                />
              ) : null}
            </Card>
            );
          }}
        />
        </>
      )}
      <Caption testID="build-label" style={[styles.build, { bottom: insets.bottom + 6 }]}>
        {buildLabel()}
      </Caption>
    </View>
  );
}

/**
 * The version in the corner of the list, so that a phone running the app
 * shows which build it is running: the `version` of app.json, as
 * `expo-constants` carries it.
 */
function buildLabel(): string {
  return `v${Constants.expoConfig?.version ?? '?'}`;
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  empty: { flex: 1, alignItems: 'center', justifyContent: 'center', gap: 8, padding: 16 },
  list: { padding: 16, paddingBottom: 32 },
  build: { position: 'absolute', left: 12 },
  devices: { flex: 1 },
  // The card has no padding of its own, so that the two buttons of a row
  // reach its edges. The marker is 44 points wide and as high as the row,
  // around a ring of 13 points.
  card: { padding: 0 },
  row: { flexDirection: 'row', alignItems: 'stretch' },
  marker: { width: 44, minHeight: 44, alignItems: 'center', justifyContent: 'center' },
  ring: { width: 13, height: 13, borderRadius: 6.5, borderWidth: 1.5 },
  rowBody: { flex: 1, justifyContent: 'center', gap: 2, paddingVertical: 12 },
  secondLine: { flexDirection: 'row', alignItems: 'center', gap: 4 },
  id: { flexShrink: 1 },
  rssi: { fontSize: 13, marginLeft: 4 },
  check: { justifyContent: 'center', paddingHorizontal: 4 },
  // The chevron's target is 44 points square, at the end of the row.
  toggle: { width: 44, minHeight: 44, alignItems: 'center', justifyContent: 'center', marginRight: 4 },
});
