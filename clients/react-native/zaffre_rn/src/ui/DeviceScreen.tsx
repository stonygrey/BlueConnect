// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Ionicons from '@expo/vector-icons/Ionicons';
import { router, type Href } from 'expo-router';
import { Pressable, ScrollView, StyleSheet, View } from 'react-native';

import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { DeviceHeader } from './DeviceHeader';
import { LinkLogCard } from './LinkLogCard';
import { usePalette } from './theme';
import { Body, Button, Caption, Card, Divider } from './widgets';

const sections: { key: string; title: string; description: string; href: Href }[] = [
  { key: 'security', title: 'Security', description: 'Register or provision each privilege tier.', href: '/security' },
  { key: 'commands', title: 'Commands', description: 'Run the temperature and advertising interval commands at either tier.', href: '/commands' },
  { key: 'firmware', title: 'Firmware', description: "Update the device's firmware.", href: '/firmware' },
  { key: 'mcumgr', title: 'MCUmgr', description: 'Run MCUmgr commands on the device.', href: '/mcumgr' },
  { key: 'soak', title: 'Soak test', description: 'Connect, send an MCUmgr echo, and disconnect, repeatedly.', href: '/soak' },
];

/** The selected device's page: one row for each section, and the link log card under them. A tap on a row opens the section's page. */
export function DeviceScreen() {
  const palette = usePalette();
  return (
    <ScrollView style={{ backgroundColor: palette.background }} contentContainerStyle={styles.content}>
      <DeviceHeader />
      <ConnectionRow />
      <Card>
        {sections.map((section, index) => (
          <View key={section.key}>
            {index > 0 ? <Divider /> : null}
            <Row title={section.title} description={section.description} testID={`section-${section.key}`} onPress={() => router.push(section.href)} />
          </View>
        ))}
      </Card>
      <LinkLogCard />
    </ScrollView>
  );
}

/** The Connect or Disconnect button, and a line that says what commands do in the present state. */
function ConnectionRow() {
  const app = useApp();
  useObservable(app.session);
  useObservable(app.commands);
  useObservable(app.loop);
  useObservable(app.selected);
  const open = app.session.peripheral(app.selected.id) !== null;
  const canConnect = app.selected.registered !== null && !app.commands.isBusy && !app.loop.isRunning;
  return (
    <View style={styles.connection}>
      {open ? (
        <Button label="Disconnect" onPress={() => void app.commands.disconnect()} disabled={app.commands.isBusy} testID="disconnect" />
      ) : (
        <Button label="Connect" variant="filled" onPress={() => void app.commands.connect()} disabled={!canConnect} testID="connect" />
      )}
      <View style={styles.rowText}>
        <Caption testID="connection">
          {open ? `Connected, ${app.session.tier} privilege. Commands use this session.` : 'Not connected. Each command connects for itself.'}
        </Caption>
      </View>
    </View>
  );
}

/** A row that opens a page: a title, a description under it, and a chevron. */
export function Row({ title, description, testID, onPress }: { title: string; description: string; testID: string; onPress: () => void }) {
  const palette = usePalette();
  return (
    <Pressable accessibilityRole="button" accessibilityLabel={title} testID={testID} onPress={onPress} style={({ pressed }) => [styles.row, pressed ? styles.pressed : null]}>
      <View style={styles.rowText}>
        <Body>{title}</Body>
        <Caption>{description}</Caption>
      </View>
      <Ionicons name="chevron-forward" size={18} color={palette.muted} />
    </Pressable>
  );
}

const styles = StyleSheet.create({
  content: { padding: 16 },
  connection: { flexDirection: 'row', alignItems: 'center', gap: 12, marginBottom: 12 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  rowText: { flex: 1 },
  pressed: { opacity: 0.6 },
});
