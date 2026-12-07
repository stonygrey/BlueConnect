// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Ionicons from '@expo/vector-icons/Ionicons';
import { Directory, File, Paths } from 'expo-file-system';
import * as Sharing from 'expo-sharing';
import { useState } from 'react';
import { Modal, Pressable, StyleSheet, Switch, View } from 'react-native';

import { LinkCapture } from '../domain/linkCapture';
import { describe } from '../domain/toasts';
import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { usePalette } from './theme';
import { Body, Button, Caption, Card, Heading } from './widgets';

/**
 * The link log card of the device page: the switch, the amount of text the
 * log holds, the Export and Clear buttons, and the Size button. Export and
 * Clear are disabled while the log holds no line. The Size button shows the
 * capacity and opens a list of the five capacities, because five buttons do
 * not fit in one row of a phone.
 */
export function LinkLogCard() {
  const app = useApp();
  useObservable(app.linkLog);
  const palette = usePalette();
  const log = app.linkLog;
  const holdsLines = log.lineCount > 0;
  const [choosing, setChoosing] = useState(false);

  /** Reports a change that the store did not take. */
  const stored = (change: Promise<void>) => {
    change.catch((e: unknown) => app.toasts.error(describe(e)));
  };

  /**
   * Writes the log to a file in the cache directory and passes the file to
   * the platform's share sheet. The folder of the previous export is deleted
   * first, because an export is as long as the capacity, up to 32 MB, and
   * nothing else removes one.
   */
  const share = async () => {
    try {
      const folder = new Directory(Paths.cache, 'link-log');
      if (folder.exists) folder.delete();
      folder.create();
      const file = new File(folder, LinkCapture.fileName(new Date()));
      file.create();
      file.write(log.export());
      await Sharing.shareAsync(file.uri, { mimeType: 'text/plain', UTI: 'public.plain-text', dialogTitle: 'Link log' });
    } catch (e) {
      app.toasts.error(`The link log was not exported: ${describe(e)}`);
    }
  };

  return (
    <Card>
      <View style={styles.title}>
        <View style={styles.titleText}>
          <Heading>Link log</Heading>
        </View>
        <Body>{log.isEnabled ? 'On' : 'Off'}</Body>
        <Switch
          accessibilityLabel="Link log"
          testID="link-log-enabled"
          value={log.isEnabled}
          onValueChange={(enabled) => stored(log.setEnabled(enabled))}
          trackColor={{ true: palette.primary }}
        />
      </View>
      <Caption>Keeps the most recent traffic of every device, with requests and responses decrypted.</Caption>
      <View style={styles.usage}>
        <Body testID="link-log-usage">{log.usageText}</Body>
      </View>
      <View style={styles.row}>
        <Button label="Export" disabled={!holdsLines} onPress={() => void share()} testID="link-log-export" />
        <Button label="Clear" disabled={!holdsLines} onPress={() => log.clear()} testID="link-log-clear" />
        <View style={styles.size}>
          <Button label={`Size: ${LinkCapture.capacityText(log.capacity)}`} onPress={() => setChoosing(true)} testID="link-log-size" />
        </View>
      </View>
      <Modal visible={choosing} transparent animationType="fade" onRequestClose={() => setChoosing(false)}>
        <Pressable accessibilityLabel="Close" style={styles.backdrop} onPress={() => setChoosing(false)}>
          <View style={[styles.menu, { backgroundColor: palette.card, borderColor: palette.border }]}>
            <Heading>Size</Heading>
            {LinkCapture.capacities.map((capacity) => (
              <Pressable
                key={capacity}
                accessibilityRole="button"
                accessibilityState={{ selected: capacity === log.capacity }}
                testID={`link-log-size-${capacity / LinkCapture.megabyte}`}
                onPress={() => {
                  setChoosing(false);
                  stored(log.setCapacity(capacity));
                }}
                style={({ pressed }) => [styles.choice, pressed ? styles.pressed : null]}
              >
                <Body>{LinkCapture.capacityText(capacity)}</Body>
                {capacity === log.capacity ? <Ionicons name="checkmark" size={18} color={palette.primary} /> : null}
              </Pressable>
            ))}
          </View>
        </Pressable>
      </Modal>
    </Card>
  );
}

const styles = StyleSheet.create({
  title: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  titleText: { flex: 1 },
  usage: { marginTop: 8 },
  row: { flexDirection: 'row', flexWrap: 'wrap', alignItems: 'center', gap: 8, marginTop: 8 },
  size: { marginLeft: 'auto' },
  backdrop: { flex: 1, alignItems: 'center', justifyContent: 'center', backgroundColor: 'rgba(0, 0, 0, 0.5)' },
  menu: { minWidth: 220, borderRadius: 12, borderWidth: StyleSheet.hairlineWidth, paddingHorizontal: 20, paddingTop: 16, paddingBottom: 8 },
  choice: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingVertical: 12 },
  pressed: { opacity: 0.6 },
});
