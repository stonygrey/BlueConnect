// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { router } from 'expo-router';
import { useEffect } from 'react';
import { ActivityIndicator, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';

import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { Row } from './DeviceScreen';
import { usePalette } from './theme';
import { Body, Button, Caption, Card, Divider, Heading } from './widgets';

const needsRegistration = 'MCUmgr needs a high privilege registration with the device.';

/**
 * The MCUmgr page: the commands, under a heading for each group. A tap on a
 * command opens its page. The device is asked which groups it serves when the
 * page opens, and the groups it does not serve are left out.
 */
export function McuMgrScreen() {
  const app = useApp();
  useObservable(app.mcuMgr);
  useObservable(app.selected);
  const palette = usePalette();
  const mcuMgr = app.mcuMgr;
  const id = app.selected.id;
  useEffect(() => {
    void mcuMgr.readGroups();
  }, [mcuMgr, id]);
  return (
    <ScrollView style={{ backgroundColor: palette.background }} contentContainerStyle={styles.content}>
      {app.selected.registered?.high == null ? <Caption>{needsRegistration}</Caption> : null}
      {mcuMgr.isReadingGroups ? (
        <View style={styles.row}>
          <ActivityIndicator color={palette.primary} />
          <Body>Reading the groups the device serves…</Body>
        </View>
      ) : null}
      {mcuMgr.groups.map((group) => (
        <View key={group.name}>
          <Heading testID={`group-${group.name}`}>{group.name}</Heading>
          <Card>
            {group.commands.map((command, index) => (
              <View key={command.name}>
                {index > 0 ? <Divider /> : null}
                <Row
                  title={command.name}
                  description={command.description}
                  testID={`command-${command.group}-${command.name}`}
                  onPress={() => router.push({ pathname: '/command', params: { group: command.group, name: command.name } })}
                />
              </View>
            ))}
          </Card>
        </View>
      ))}
    </ScrollView>
  );
}

/** One MCUmgr command: a field for each parameter, the Run button, and what the device returned. */
export function McuMgrCommandScreen({ group, name }: { group: string; name: string }) {
  const app = useApp();
  useObservable(app.mcuMgr);
  useObservable(app.selected);
  useObservable(app.commands);
  useObservable(app.loop);
  useObservable(app.registrations);
  const palette = usePalette();
  const mcuMgr = app.mcuMgr;
  useEffect(() => mcuMgr.open(group, name), [mcuMgr, group, name]);
  const command = mcuMgr.command;
  if (command === null || command.group !== group || command.name !== name) return null;
  const registered = app.selected.registered?.high != null;
  const canRun = registered && app.registrations.isLoaded && !app.commands.isBusy && !app.loop.isRunning;
  const table = mcuMgr.table;
  return (
    <ScrollView style={{ backgroundColor: palette.background }} contentContainerStyle={styles.content} keyboardShouldPersistTaps="handled">
      <Body>{command.description}</Body>
      {command.parameters.map((parameter) => (
        <View key={parameter.name} style={styles.field}>
          <TextInput
            style={[styles.input, { color: palette.text, borderColor: palette.border }]}
            value={mcuMgr.inputs[parameter.name] ?? ''}
            onChangeText={(value) => mcuMgr.setInput(parameter.name, value)}
            placeholder={parameter.optional === true ? `${parameter.name} (optional)` : parameter.name}
            placeholderTextColor={palette.muted}
            autoCapitalize="none"
            autoCorrect={false}
            testID={`input-${parameter.name}`}
          />
          <Caption>{parameter.description}</Caption>
        </View>
      ))}
      <View style={styles.row}>
        <Button label="Run" variant="filled" disabled={!canRun} onPress={() => void mcuMgr.run()} testID="run" />
        {mcuMgr.isRunning ? <ActivityIndicator color={palette.primary} /> : null}
      </View>
      {registered ? null : <Caption>{needsRegistration}</Caption>}
      {mcuMgr.status.length > 0 ? <Body testID="status">{mcuMgr.status}</Body> : null}
      {table !== null ? (
        <Card style={styles.table} testID="table">
          <ScrollView horizontal>
            {/* The table is laid out by column, so that each column is as wide as its widest cell. */}
            {table.columns.map((column, index) => (
              <View key={column} style={styles.column}>
                <Text style={[styles.cell, styles.bold, { color: palette.text }]} numberOfLines={1}>
                  {column}
                </Text>
                {table.rows.map((row, rowIndex) => (
                  <Text key={rowIndex} style={[styles.cell, { color: palette.text }]} numberOfLines={1}>
                    {row[index] ?? ''}
                  </Text>
                ))}
              </View>
            ))}
          </ScrollView>
        </Card>
      ) : null}
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  content: { padding: 16, gap: 8 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 12, marginTop: 4 },
  field: { gap: 4, marginTop: 4 },
  input: { borderWidth: 1, borderRadius: 8, paddingHorizontal: 12, paddingVertical: 10, fontSize: 15 },
  table: { marginTop: 4 },
  column: { marginRight: 16 },
  cell: { fontSize: 13, lineHeight: 22 },
  bold: { fontWeight: '600' },
});
