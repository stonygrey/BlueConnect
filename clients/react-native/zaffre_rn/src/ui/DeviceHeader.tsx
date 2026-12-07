// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Ionicons from '@expo/vector-icons/Ionicons';
import { StyleSheet, Text, View } from 'react-native';

import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { usePalette } from './theme';

/**
 * The name of the device selected in the device list, shown on the device
 * page. The section pages do not repeat it: two pages with the same heading
 * in the same place show the heading twice while one page replaces the other.
 * The line is empty when no device is selected, and keeps its height so that
 * the content below it does not move.
 */
export function DeviceHeader() {
  const app = useApp();
  useObservable(app.selected);
  useObservable(app.registrations);
  const palette = usePalette();
  const selected = app.selected;
  const registered = selected.registered;
  return (
    <View style={styles.row}>
      <Text style={[styles.name, { color: palette.text }]} testID="selected-name" numberOfLines={1}>
        {selected.name ?? ' '}
      </Text>
      {/* The same icons as the device list: an arrow for each tier the app holds a registration in. */}
      {registered?.high ? <Ionicons name="arrow-up" size={20} color={palette.success} accessibilityLabel="registered: high" /> : null}
      {registered?.low ? <Ionicons name="arrow-down" size={20} color={palette.success} accessibilityLabel="registered: low" /> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: 8, marginBottom: 8 },
  name: { fontSize: 22, fontWeight: '600' },
});
