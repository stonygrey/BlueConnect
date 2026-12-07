// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Ionicons from '@expo/vector-icons/Ionicons';
import { Directory, File, Paths } from 'expo-file-system';
import * as Sharing from 'expo-sharing';
import { useMemo, useRef, useState } from 'react';
import { Modal, Platform, Pressable, StyleSheet, Text, View, type GestureResponderEvent } from 'react-native';

import { soakSummary, type SoakView } from '../domain/soakChart';
import { soakCsv, soakFileName } from '../domain/soakCsv';
import { describe } from '../domain/toasts';
import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { DrawingView } from './DrawingView';
import { pagePalette, soakFile, soakPage } from './soakDrawing';
import { usePalette } from './theme';
import { Body, Caption, Card, Heading } from './widgets';

/** A column of the graph that the user tapped. `run` is `SoakLoop.started` of the run it belongs to. */
interface Selection {
  readonly run: number | null;
  readonly column: number;
}

/**
 * The Connect time card of the Soak test page: the graph of the samples of
 * `SoakLoop`, the switch between its two views, and the Share menu. With no
 * sample the card shows a line of text in place of the graph, and Share is
 * disabled.
 *
 * A tap on the plot, or on the strip of failed cycles under it, selects the
 * column at that position, and the graph marks that column and prints its
 * cycle, time, and outcome. A tap on the selected column clears the
 * selection. The selection is kept with the start time of
 * its run, so the first sample of the next run is drawn without it.
 */
export function SoakChartCard() {
  const app = useApp();
  useObservable(app.loop);
  const palette = usePalette();
  const loop = app.loop;
  const samples = loop.samples;
  const hasSamples = samples.length > 0;
  const [view, setView] = useState<SoakView>('run');
  const [selection, setSelection] = useState<Selection | null>(null);
  const [tapWidth, setTapWidth] = useState(0);
  const [choosing, setChoosing] = useState(false);
  const chosen = useRef<(() => void) | null>(null);
  const selected = selection !== null && selection.run === loop.started ? selection.column : null;

  // The loop notifies every second for the elapsed time, and `samples` is a
  // new array only when a cycle has finished. The graph is laid out again
  // for a new array, a change of view, a tap, or a change of theme, and not
  // for the clock.
  const chart = useMemo(() => soakPage(samples, view, pagePalette(palette), selected), [samples, view, palette, selected]);
  const summary = useMemo(() => soakSummary(samples), [samples]);

  const select = (event: GestureResponderEvent) => {
    if (tapWidth <= 0 || chart.columns === 0) return;
    const column = Math.min(chart.columns - 1, Math.max(0, Math.floor((event.nativeEvent.locationX / tapWidth) * chart.columns)));
    setSelection(selected === column ? null : { run: loop.started, column });
  };

  /**
   * Writes `text` to a file in the cache directory, named for the start of
   * the run, and passes the file to the platform's share sheet. The folder
   * of the previous share is deleted first, because nothing else removes it.
   */
  const share = async (extension: string, mimeType: string, uti: string, text: () => string) => {
    try {
      const folder = new Directory(Paths.cache, 'soak');
      if (folder.exists) folder.delete();
      folder.create();
      const file = new File(folder, soakFileName(loop.started ?? Date.now(), extension));
      file.create();
      file.write(text());
      await Sharing.shareAsync(file.uri, { mimeType, UTI: uti, dialogTitle: 'Soak test' });
    } catch (e) {
      app.toasts.error(`The soak test was not shared: ${describe(e)}`);
    }
  };

  /**
   * Closes the Share menu and then runs `action`. On iOS the share sheet
   * cannot be presented until the modal of the menu has been dismissed, so
   * there the action waits for the modal's `onDismiss`. Android shows the
   * share sheet over the closing modal, so there the action runs at once.
   */
  const choose = (action: () => void) => {
    setChoosing(false);
    if (Platform.OS === 'ios') {
      chosen.current = action;
    } else {
      action();
    }
  };
  const dismissed = () => {
    const action = chosen.current;
    chosen.current = null;
    action?.();
  };

  const segment = (value: SoakView, label: string, testID: string, end: 'left' | 'right') => {
    const shown = view === value;
    return (
      <Pressable
        accessibilityRole="button"
        accessibilityState={{ selected: shown }}
        testID={testID}
        onPress={() => setView(value)}
        style={[styles.segment, end === 'left' ? styles.leftSegment : styles.rightSegment, { borderColor: palette.primary }, shown ? { backgroundColor: palette.primary } : null]}
      >
        <Text style={[styles.segmentLabel, { color: shown ? palette.onPrimary : palette.text }]}>{label}</Text>
      </Pressable>
    );
  };

  const tapArea = {
    left: `${(chart.tapArea.left / chart.width) * 100}%`,
    top: `${(chart.tapArea.top / chart.height) * 100}%`,
    width: `${(chart.tapArea.width / chart.width) * 100}%`,
    height: `${(chart.tapArea.height / chart.height) * 100}%`,
  } as const;

  return (
    <Card>
      <View style={styles.header}>
        <View style={styles.headerText}>
          <Heading>Connect time</Heading>
          <Caption testID="soak-caption">{chart.caption}</Caption>
        </View>
        <Pressable
          accessibilityRole="button"
          accessibilityLabel="Share"
          accessibilityState={{ disabled: !hasSamples }}
          disabled={!hasSamples}
          testID="soak-share"
          onPress={() => setChoosing(true)}
          style={({ pressed }) => [styles.shareButton, !hasSamples ? styles.disabled : null, pressed ? styles.pressed : null]}
        >
          <Ionicons name="share-social-outline" size={22} color={palette.primary} />
        </Pressable>
      </View>
      <View style={styles.segments}>
        {segment('run', 'Duration', 'soak-view-run', 'left')}
        {segment('distribution', 'Distribution', 'soak-view-distribution', 'right')}
      </View>
      {hasSamples ? (
        <>
          <DrawingView drawing={chart} label={summary} testID="soak-chart">
            {chart.columns > 0 ? (
              <Pressable
                accessible={false}
                importantForAccessibility="no"
                style={[styles.tapArea, tapArea]}
                onLayout={(event) => setTapWidth(event.nativeEvent.layout.width)}
                onPress={select}
              />
            ) : null}
          </DrawingView>
          {chart.note !== null ? <Caption testID="soak-note">{chart.note}</Caption> : null}
        </>
      ) : (
        <Body color={palette.muted} testID="soak-empty">
          No cycle has finished.
        </Body>
      )}
      <Modal visible={choosing} transparent animationType="fade" onRequestClose={() => setChoosing(false)} onDismiss={dismissed}>
        <Pressable accessibilityLabel="Close" style={styles.backdrop} onPress={() => setChoosing(false)}>
          <View style={[styles.menu, { backgroundColor: palette.card, borderColor: palette.border }]}>
            <Heading>Share</Heading>
            <Pressable
              accessibilityRole="button"
              testID="soak-share-data"
              onPress={() => choose(() => void share('csv', 'text/csv', 'public.comma-separated-values-text', () => soakCsv(samples)))}
              style={({ pressed }) => [styles.choice, pressed ? styles.pressed : null]}
            >
              <Body>Share data (CSV)</Body>
            </Pressable>
            <Pressable
              accessibilityRole="button"
              testID="soak-share-image"
              onPress={() =>
                choose(() => void share('svg', 'image/svg+xml', 'public.svg-image', () => soakFile(loop.deviceName, loop.started ?? Date.now(), samples, view)))
              }
              style={({ pressed }) => [styles.choice, pressed ? styles.pressed : null]}
            >
              <Body>Share image (SVG)</Body>
            </Pressable>
          </View>
        </Pressable>
      </Modal>
    </Card>
  );
}

const styles = StyleSheet.create({
  header: { flexDirection: 'row', alignItems: 'flex-start', gap: 8 },
  headerText: { flex: 1 },
  shareButton: { width: 44, height: 44, alignItems: 'center', justifyContent: 'center', marginTop: -10, marginRight: -10 },
  segments: { flexDirection: 'row', marginTop: 10, marginBottom: 12 },
  segment: { flex: 1, minHeight: 36, alignItems: 'center', justifyContent: 'center', borderWidth: 1, paddingHorizontal: 12 },
  leftSegment: { borderTopLeftRadius: 18, borderBottomLeftRadius: 18 },
  rightSegment: { borderTopRightRadius: 18, borderBottomRightRadius: 18, borderLeftWidth: 0 },
  segmentLabel: { fontSize: 14, fontWeight: '600' },
  tapArea: { position: 'absolute' },
  backdrop: { flex: 1, alignItems: 'center', justifyContent: 'center', backgroundColor: 'rgba(0, 0, 0, 0.5)' },
  menu: { minWidth: 240, borderRadius: 12, borderWidth: StyleSheet.hairlineWidth, paddingHorizontal: 20, paddingTop: 16, paddingBottom: 8 },
  choice: { paddingVertical: 14 },
  disabled: { opacity: 0.4 },
  pressed: { opacity: 0.6 },
});
