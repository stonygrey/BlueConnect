// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { Platform, StyleSheet, Text, View } from 'react-native';

import type { InfoRow } from '../domain/advertisementText';
import { usePalette } from './theme';

/** The monospace font of each platform. Android has no Menlo, and iOS has no font named monospace. */
export const monoFont = Platform.select({ ios: 'Menlo', default: 'monospace' });

/**
 * A two-column list: the label on the left, the value on the right, and the
 * row's detail in small text under the value. Each value has the testID
 * `<testPrefix>-<row key>`.
 */
export function InfoRows({ rows, testPrefix }: { rows: readonly InfoRow[]; testPrefix: string }) {
  const palette = usePalette();
  return (
    <View style={styles.list}>
      {rows.map((row) => (
        <View key={row.key} style={styles.row}>
          <Text style={[styles.label, { color: palette.muted }]}>{row.label}</Text>
          <View style={styles.valueColumn}>
            <Text style={[styles.value, { color: palette.text }, row.mono ? { fontFamily: monoFont } : null]} testID={`${testPrefix}-${row.key}`}>
              {row.value}
            </Text>
            {row.detail !== undefined ? <Text style={[styles.detail, { color: palette.muted }]}>{row.detail}</Text> : null}
          </View>
        </View>
      ))}
    </View>
  );
}

const styles = StyleSheet.create({
  list: { gap: 8 },
  row: { flexDirection: 'row', gap: 12 },
  label: { width: 112, fontSize: 13 },
  valueColumn: { flex: 1 },
  value: { fontSize: 14 },
  detail: { fontSize: 12, marginTop: 1 },
});
