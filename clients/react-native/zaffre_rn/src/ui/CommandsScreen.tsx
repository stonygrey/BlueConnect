// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { useState } from 'react';
import { ScrollView, StyleSheet, TextInput, View } from 'react-native';

import { tierInfo, type Tier } from '../data/registrationRepository';
import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { usePalette } from './theme';
import { Button, Card, Heading, Title } from './widgets';

/** The Commands page: a High or Low choice, and the tier's Temperature and Advertising interval cards below it. */
export function CommandsScreen() {
  const palette = usePalette();
  const [tier, setTier] = useState<Tier>('high');
  return (
    <ScrollView style={{ backgroundColor: palette.background }} contentContainerStyle={styles.content} keyboardShouldPersistTaps="handled">
      <View style={styles.tiers}>
        <Button label="High" variant={tier === 'high' ? 'filled' : 'outlined'} onPress={() => setTier('high')} testID="tier-high" />
        <Button label="Low" variant={tier === 'low' ? 'filled' : 'outlined'} onPress={() => setTier('low')} testID="tier-low" />
      </View>
      {/* The key gives each tier its own state, which holds the text fields. */}
      <TierCommands key={tier} tier={tier} />
    </ScrollView>
  );
}

/**
 * One tier's Temperature and Advertising interval cards. The device enforces
 * the tier, so on Low the advertising interval commands come back
 * `PERMISSION_DENIED`. A card's bar is blue when the tier may run its commands
 * and red when the device will refuse them.
 */
function TierCommands({ tier }: { tier: Tier }) {
  const app = useApp();
  useObservable(app.commands);
  useObservable(app.loop);
  useObservable(app.selected);
  useObservable(app.registrations);
  const palette = usePalette();
  // The advertising interval in milliseconds that the next Write sends. A
  // Read or a Write replaces it with the interval the device returned.
  const [interval, setInterval] = useState('100');
  const canRun = app.actions.canRun;
  const inputStyle = [styles.input, { color: palette.text, borderColor: palette.border }];
  const show = (value: number | null) => {
    if (value !== null) setInterval(String(value));
  };
  return (
    <>
      <Title>{tierInfo[tier].title}</Title>
      <Card style={styles.permitted}>
        <View style={styles.titleRow}>
          <View style={styles.rowText}>
            <Heading>Temperature</Heading>
          </View>
          <Button label="Read" onPress={() => app.actions.readTemperature(tier)} disabled={!canRun} testID={`temperature-read-${tier}`} />
        </View>
      </Card>
      <Card style={tier === 'high' ? styles.permitted : styles.refused}>
        <Heading>Advertising interval</Heading>
        <TextInput style={inputStyle} value={interval} onChangeText={setInterval} keyboardType="number-pad" placeholder="Milliseconds" placeholderTextColor={palette.muted} testID={`interval-input-${tier}`} />
        <View style={styles.row}>
          <Button label="Read" onPress={async () => show(await app.actions.readInterval(tier))} disabled={!canRun} testID={`interval-read-${tier}`} />
          <Button label="Write" onPress={async () => show(await app.actions.writeInterval(tier, interval))} disabled={!canRun} testID={`interval-write-${tier}`} />
        </View>
      </Card>
    </>
  );
}

const styles = StyleSheet.create({
  content: { padding: 16 },
  tiers: { flexDirection: 'row', gap: 8, marginBottom: 12 },
  permitted: { borderLeftWidth: 4, borderLeftColor: '#0014A8' },
  refused: { borderLeftWidth: 4, borderLeftColor: '#C62828' },
  row: { flexDirection: 'row', alignItems: 'center', gap: 12, marginTop: 8 },
  titleRow: { flexDirection: 'row', alignItems: 'center', gap: 12 },
  rowText: { flex: 1 },
  input: { borderWidth: 1, borderRadius: 8, paddingHorizontal: 12, paddingVertical: 10, fontSize: 15, marginTop: 4 },
});
