// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Ionicons from '@expo/vector-icons/Ionicons';
import Constants from 'expo-constants';
import type { Advertisement } from '@stonygrey/blueconnect';
import { ActivityIndicator, FlatList, Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { pairedAs } from '../data/pairingRepository';
import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { Chip } from './DeviceHeader';
import { usePalette } from './theme';
import { Body, Caption, Card, Title } from './widgets';

/**
 * The Devices tab: the devices that are advertising, each with its name, id,
 * the tiers the app is paired in, a padlock for an advertised pairing, and
 * RSSI. A paired device shows as "Verdigris" unless it is in pairing mode.
 * Tapping a row selects the device and calls `onSelect`, which opens the Noise
 * tab.
 */
export function ScanScreen({ onSelect }: { onSelect: (device: Advertisement) => void }) {
  const app = useApp();
  useObservable(app.scan);
  useObservable(app.selected);
  useObservable(app.pairings);
  const palette = usePalette();
  const insets = useSafeAreaInsets();
  const { devices, scanFailure } = app.scan;
  return (
    <View style={[styles.screen, { backgroundColor: palette.background }]}>
      <View style={styles.header}>
        <Title>Select a device</Title>
      </View>
      {devices.length === 0 ? (
        <View style={styles.empty}>
          {scanFailure !== null ? (
            <Body color={palette.error}>{scanFailure}</Body>
          ) : (
            <>
              <ActivityIndicator color={palette.primary} />
              <Body>Scanning for Verdigris devices…</Body>
            </>
          )}
        </View>
      ) : (
        <FlatList
          data={devices}
          keyExtractor={(device) => device.id}
          contentContainerStyle={styles.list}
          renderItem={({ item }) => {
            const paired = app.pairings.device(item.id);
            const mark = paired ? pairedAs(paired) : null;
            return (
            <Pressable
              accessibilityRole="button"
              accessibilityLabel={[item.localName, item.id, mark].filter(Boolean).join(', ')}
              testID="device-row"
              onPress={() => {
                app.scan.select(item);
                onSelect(item);
              }}
            >
              <Card style={styles.row}>
                <View style={styles.rowText}>
                  <Body>{item.localName}</Body>
                  <Caption>{item.id}</Caption>
                </View>
                {mark ? <Chip text={mark} color={palette.success} /> : null}
                <Ionicons name={item.isSecured ? 'lock-closed' : 'lock-open'} size={18} color={item.isSecured ? palette.success : palette.muted} />
                {item.isConnectable ? null : <Caption color={palette.warning}> not connectable</Caption>}
                <Text style={[styles.rssi, { color: palette.text }]}>{item.rssi.valueDbm} dBm</Text>
                {item.id === app.selected.id ? <Ionicons name="checkmark" size={18} color={palette.primary} /> : null}
              </Card>
            </Pressable>
            );
          }}
        />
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
  header: { padding: 16 },
  empty: { flex: 1, alignItems: 'center', justifyContent: 'center', gap: 8, padding: 16 },
  list: { paddingHorizontal: 16, paddingBottom: 32 },
  build: { position: 'absolute', left: 12 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 4 },
  rowText: { flex: 1 },
  rssi: { fontSize: 13, marginLeft: 8 },
});
