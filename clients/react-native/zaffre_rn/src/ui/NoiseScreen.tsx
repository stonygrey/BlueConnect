// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { useState } from 'react';
import { ScrollView, StyleSheet, View } from 'react-native';

import { originLabels, tierInfo, type Tier, type TierPairing } from '../data/pairingRepository';
import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { DeviceHeader } from './DeviceHeader';
import { QrScanModal } from './QrScanModal';
import { usePalette } from './theme';
import { Body, Button, Caption, Card, Divider, Heading } from './widgets';

/** The Noise tab: the app's pairings with the selected device, one card per tier, High first. */
export function NoiseScreen() {
  const palette = usePalette();
  return (
    <ScrollView style={{ backgroundColor: palette.background }} contentContainerStyle={styles.content}>
      <DeviceHeader />
      <Body>Noise XX link security; each tier is enabled independently.</Body>
      <Caption>Pair: Mutual key pinning, confirmed with the board's button.</Caption>
      <View style={styles.gap} />
      <PairingCard tier="high" />
      <PairingCard tier="low" />
    </ScrollView>
  );
}

export function PairingCard({ tier }: { tier: Tier }) {
  const app = useApp();
  useObservable(app.pairings);
  useObservable(app.commands);
  useObservable(app.loop);
  useObservable(app.selected);
  useObservable(app.scan);
  const [scanning, setScanning] = useState(false);
  const palette = usePalette();
  if (!app.pairings.isLoaded) {
    return (
      <Card>
        <Body>Loading credentials…</Body>
      </Card>
    );
  }
  const info = tierInfo[tier];
  const pairing = app.pairings.pairing(app.selected.id, tier);
  const advertising = app.scan.isAdvertising(app.selected.id);
  const canRun = app.actions.canRun;
  const state = pairing ? originLabels[pairing.origin] : 'Unsecured';
  const result = app.commands.pairResult(tier);
  return (
    <Card>
      <Heading testID={`title-${tier}`}>
        {info.title}: {state}
      </Heading>
      <Caption testID={`status-${tier}`}>{status(tier, pairing, advertising)}</Caption>
      <View style={styles.gap} />
      {pairing ? (
        <View style={styles.row}>
          <Button label="Unpair" onPress={() => app.actions.unpair(tier)} disabled={!canRun} testID={`unpair-${tier}`} />
        </View>
      ) : (
        <View style={styles.row}>
          <Button label="Pair" variant="filled" onPress={() => app.actions.pair(tier)} disabled={!canRun} testID={`pair-${tier}`} />
          <Caption style={styles.rowText}>Confirm with {info.button}</Caption>
        </View>
      )}
      {pairing ? null : (
        <>
          <Divider />
          <View style={styles.row}>
            <Button label="Scan QR" onPress={() => setScanning(true)} disabled={!app.actions.canScan} testID={`scan-${tier}`} />
            <Caption style={styles.rowText}>Provision from the QR created over USB, or an enrollment card.</Caption>
          </View>
        </>
      )}
      {result.length > 0 ? (
        <Caption testID={`result-${tier}`} color={palette.text}>
          {result}
        </Caption>
      ) : null}
      <QrScanModal
        visible={scanning}
        onClose={() => setScanning(false)}
        onResult={(text) => {
          setScanning(false);
          app.actions.provision(tier, text);
        }}
      />
    </Card>
  );
}

/**
 * The scanner lists a device under its device id only when its tokens match one
 * of the app's pairings. A paired device in the scan list is therefore one the
 * app can open a session with.
 */
function status(tier: Tier, pairing: TierPairing | null, advertising: boolean): string {
  if (pairing === null) return `Not paired (${tier}). Pair to run this page's commands`;
  if (advertising) return 'Sessions are encrypted.';
  return `Paired (${tier}), but the device is not advertising to this app. It may be out of range, or it may have been reset. Unpair to start over.`;
}

const styles = StyleSheet.create({
  content: { padding: 16 },
  gap: { height: 8 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 12 },
  rowText: { flex: 1 },
});
