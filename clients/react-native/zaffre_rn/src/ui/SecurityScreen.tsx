// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { useState } from 'react';
import { ScrollView, StyleSheet, View } from 'react-native';

import { originLabels, tierInfo, type Tier, type TierRegistration } from '../data/registrationRepository';
import { confirmButton } from '../domain/deviceModels';
import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { QrScanModal } from './QrScanModal';
import { usePalette } from './theme';
import { Body, Button, Caption, Card, Divider, Heading } from './widgets';

/** The Security page: the app's registrations with the selected device, one card per tier, High first. */
export function SecurityScreen() {
  const palette = usePalette();
  return (
    <ScrollView style={{ backgroundColor: palette.background }} contentContainerStyle={styles.content}>
      <Body>Noise XX link security; each tier is enabled independently.</Body>
      <Caption>Register: Mutual key pinning, confirmed with the board's button.</Caption>
      <View style={styles.gap} />
      <RegistrationCard tier="high" />
      <RegistrationCard tier="low" />
    </ScrollView>
  );
}

export function RegistrationCard({ tier }: { tier: Tier }) {
  const app = useApp();
  useObservable(app.registrations);
  useObservable(app.commands);
  useObservable(app.loop);
  useObservable(app.selected);
  useObservable(app.scan);
  const [scanning, setScanning] = useState(false);
  const palette = usePalette();
  if (!app.registrations.isLoaded) {
    return (
      <Card>
        <Body>Loading credentials…</Body>
      </Card>
    );
  }
  const info = tierInfo[tier];
  const registration = app.registrations.registration(app.selected.id, tier);
  const advertising = app.scan.isAdvertising(app.selected.id);
  const canRun = app.actions.canRun;
  const state = registration ? originLabels[registration.origin] : 'Unsecured';
  const result = app.commands.registerResult(tier);
  return (
    <Card>
      <Heading testID={`title-${tier}`}>
        {info.title}: {state}
      </Heading>
      <Caption testID={`status-${tier}`}>{status(tier, registration, advertising)}</Caption>
      <View style={styles.gap} />
      {registration ? (
        <View style={styles.row}>
          <Button label="Unregister" onPress={() => app.actions.unregister(tier)} disabled={!canRun} testID={`unregister-${tier}`} />
        </View>
      ) : (
        <View style={styles.row}>
          <Button label="Register" variant="filled" onPress={() => app.actions.register(tier)} disabled={!canRun} testID={`register-${tier}`} />
          <Caption style={styles.rowText} testID={`confirm-${tier}`}>
            Confirm with {confirmButton(tier)}
          </Caption>
        </View>
      )}
      {registration ? null : (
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
 * of the app's registrations. A registered device in the scan list is therefore one the
 * app can open a session with.
 */
function status(tier: Tier, registration: TierRegistration | null, advertising: boolean): string {
  if (registration === null) return `Not registered (${tier}). Register to run this page's commands`;
  if (advertising) return 'Sessions are encrypted.';
  return `Registered (${tier}), but the device is not advertising to this app. It may be out of range, or it may have been reset. Unregister to start over.`;
}

const styles = StyleSheet.create({
  content: { padding: 16 },
  gap: { height: 8 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 12 },
  rowText: { flex: 1 },
});
