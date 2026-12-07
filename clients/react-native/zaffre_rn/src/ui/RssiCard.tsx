// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { useMemo } from 'react';
import { StyleSheet, View } from 'react-native';

import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { DrawingView } from './DrawingView';
import { rssiGraph, rssiSummary } from './rssiDrawing';
import { usePalette } from './theme';
import { Card, Heading } from './widgets';

/**
 * The Signal strength card of the device list page: the graph of
 * `ScanModel.history`. The page shows it above the list and outside the
 * list's scroll view, so the line of a device far down the list can be seen
 * when its marker is tapped. The markers that colour the lines are in the
 * rows of the list.
 */
export function RssiCard() {
  const app = useApp();
  useObservable(app.scan);
  const palette = usePalette();
  const { history, colours } = app.scan;

  // The scan model notifies twice a second for the list, and `history` is a
  // new object once a second. The graph is laid out again for new readings,
  // a toggled colour, or a change of theme.
  const graph = useMemo(() => rssiGraph(history, colours, palette), [history, colours, palette]);

  return (
    <Card style={styles.card} testID="rssi-card">
      <Heading>Signal strength</Heading>
      <View style={styles.graph}>
        <DrawingView drawing={graph} label={rssiSummary(history)} testID="rssi-graph" />
      </View>
    </Card>
  );
}

const styles = StyleSheet.create({
  card: { marginHorizontal: 16, marginTop: 16, marginBottom: 0 },
  graph: { marginVertical: 8 },
});
