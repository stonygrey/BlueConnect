// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { ScrollView, StyleSheet } from 'react-native';

import { usePalette } from './theme';
import { UpdateCard } from './UpdateCard';

/** The Firmware page: the firmware update card. */
export function FirmwareScreen() {
  const palette = usePalette();
  return (
    <ScrollView style={{ backgroundColor: palette.background }} contentContainerStyle={styles.content}>
      <UpdateCard />
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  content: { padding: 16 },
});
