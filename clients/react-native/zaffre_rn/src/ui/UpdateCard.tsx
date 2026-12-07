// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import * as DocumentPicker from 'expo-document-picker';
import { File } from 'expo-file-system';
import { StyleSheet, View } from 'react-native';

import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { usePalette } from './theme';
import { Body, Button, Caption, Card, Heading } from './widgets';

/**
 * The firmware update card of the Firmware page: the version the device runs, the
 * image file to send, and the update's progress. The device accepts an update
 * only on a high privilege session, so the buttons need a high registration.
 */
export function UpdateCard() {
  const app = useApp();
  useObservable(app.update);
  useObservable(app.selected);
  useObservable(app.commands);
  useObservable(app.loop);
  useObservable(app.registrations);
  const palette = usePalette();
  const update = app.update;
  const registered = app.selected.registered?.high != null;
  const canRun = registered && !app.commands.isBusy && !app.loop.isRunning;
  const image = update.image;

  /** Shows the platform's file picker and passes the chosen file to the update model. */
  const choose = async () => {
    try {
      const result = await DocumentPicker.getDocumentAsync({ copyToCacheDirectory: true });
      const asset = result.canceled ? null : result.assets[0];
      if (asset != null) update.choose(asset.name, await new File(asset.uri).bytes());
    } catch (e) {
      app.toasts.error(String(e));
    }
  };

  return (
    <Card>
      <Heading>Firmware update</Heading>
      <Body testID="update-device-version">{`Device: ${update.deviceVersion ?? 'version not read yet'}`}</Body>
      <Body testID="update-image">
        {image === null ? 'Image: none chosen' : `Image: ${image.name}, version ${image.version}, ${image.bytes.length} bytes`}
      </Body>
      <View style={styles.row}>
        <Button label="Read version" disabled={!canRun} onPress={() => void update.readVersion()} testID="update-read" />
        <Button label="Choose image" disabled={update.isRunning} onPress={() => void choose()} testID="update-choose" />
      </View>
      <View style={styles.row}>
        <Button label="Update" variant="filled" disabled={!canRun || image === null} onPress={() => void update.start()} testID="update-start" />
        <Button label="Cancel" disabled={!update.isRunning} onPress={() => update.cancel()} testID="update-cancel" />
      </View>
      {update.progress !== null ? (
        <View style={[styles.track, { backgroundColor: palette.border }]} testID="update-progress">
          <View style={[styles.bar, { backgroundColor: palette.primary, width: `${Math.round(update.progress * 100)}%` }]} />
        </View>
      ) : null}
      {update.status.length > 0 ? <Body testID="update-status">{update.status}</Body> : null}
      {!registered ? <Caption>An update needs a high privilege registration with the device.</Caption> : null}
    </Card>
  );
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', gap: 8, marginTop: 8 },
  track: { height: 6, borderRadius: 3, overflow: 'hidden', marginTop: 8 },
  bar: { height: 6 },
});
