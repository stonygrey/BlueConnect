// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { StyleSheet, Text, View } from 'react-native';

import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { usePalette } from './theme';

/**
 * The device selected on the Devices tab, which this tab's commands go to.
 * The line is empty when no device is selected, and keeps its height so that
 * the content below it does not move.
 */
export function DeviceHeader() {
  const app = useApp();
  useObservable(app.selected);
  const palette = usePalette();
  const selected = app.selected;
  const paired = selected.paired !== null;
  return (
    <View style={styles.row}>
      <Text style={[styles.name, { color: palette.text }]} testID="selected-name" numberOfLines={1}>
        {selected.name ?? ' '}
      </Text>
      {selected.id !== null ? <Chip text={paired ? 'paired' : 'selected'} color={paired ? palette.success : palette.primary} testID="selected-state" /> : null}
    </View>
  );
}

export function Chip({ text, color, testID }: { text: string; color: string; testID?: string }) {
  const palette = usePalette();
  return (
    <View style={[styles.chip, { borderColor: color }]}>
      <Text style={[styles.chipText, { color: palette.text }]} testID={testID}>
        {text}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: 8, marginBottom: 8 },
  name: { fontSize: 22, fontWeight: '600' },
  chip: { borderWidth: 1, borderRadius: 12, paddingHorizontal: 8, paddingVertical: 2 },
  chipText: { fontSize: 12 },
});
