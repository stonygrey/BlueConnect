// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import type { Advertisement } from '@stonygrey/blueconnect';
import { Platform, StyleSheet, View } from 'react-native';

import { hasBytes, selectedRows } from '../domain/advertisementText';
import { InfoRows } from './InfoRows';
import { Button, Divider } from './widgets';

/**
 * The lower part of a device list row that the row's chevron button expands:
 * what the device's advertisement says, then the Raw and All fields buttons.
 * Raw is shown only where the platform gives the received bytes, which is
 * Android.
 */
export function AdvertisementSummary({
  advertisement,
  onRaw,
  onAllFields,
}: {
  advertisement: Advertisement;
  onRaw: () => void;
  onAllFields: () => void;
}) {
  const rows = selectedRows(advertisement, Date.now(), Platform.OS === 'ios');
  return (
    <View style={styles.details} testID="advertisement-summary">
      <Divider />
      <InfoRows rows={rows} testPrefix="summary" />
      <View style={styles.buttons}>
        {hasBytes(advertisement) ? <Button label="Raw" onPress={onRaw} testID="summary-raw" /> : null}
        <Button label="All fields" onPress={onAllFields} testID="summary-all-fields" />
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  details: { paddingHorizontal: 16, paddingBottom: 16 },
  buttons: { flexDirection: 'row', alignItems: 'center', gap: 8, marginTop: 16 },
});
