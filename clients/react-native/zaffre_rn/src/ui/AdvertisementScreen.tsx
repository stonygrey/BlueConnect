// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Ionicons from '@expo/vector-icons/Ionicons';
import { Directory, File, Paths } from 'expo-file-system';
import * as Sharing from 'expo-sharing';
import { useState } from 'react';
import { Clipboard, Platform, Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';

import { rawFileName, rawSections, rawText, type ByteKind, type RawSection } from '../domain/advertisementBytes';
import { fieldSections, hasBytes, identityRows, receptionRows, type FieldCard, type FieldSection } from '../domain/advertisementText';
import { modelTitle } from '../domain/deviceModels';
import { describe } from '../domain/toasts';
import { useApp } from '../state/container';
import { useObservable } from '../state/observable';
import { InfoRows, monoFont } from './InfoRows';
import { usePalette } from './theme';
import { Body, Button, Caption, Card, Heading } from './widgets';

export type AdvertisementView = 'decoded' | 'raw';

/** The text colour on the pastel byte colours of the design. */
const onPastel = '#141218';
/** The dark cells of the design: the length and type bytes, and the reserved status bits. */
const darkCell = { backgroundColor: '#36343B', color: '#CAC4D0' };

const byteColours: Record<Exclude<ByteKind, 'head' | 'unused'>, string> = {
  flags: '#9EC5FF',
  company: '#C4B5FD',
  status: '#F2C14E',
  version: '#A8D58A',
  low: '#7FD8C8',
  high: '#F5A3C7',
  uuid: '#9EC5FF',
  name: '#7FD8C8',
  other: '#CFD8DC',
};

/**
 * The Advertisement page of the device with `deviceId`, which need not be the
 * selected device: the decoded view, and on
 * Android the Raw view of the received bytes, chosen with the segmented
 * control at the top. iOS gives no bytes, so there the page has no control
 * and shows the decoded view. The page follows the device list's sample of
 * the scanner, which is taken every 500 ms.
 */
export function AdvertisementScreen({ deviceId, initialView }: { deviceId: string; initialView: AdvertisementView }) {
  const app = useApp();
  useObservable(app.scan);
  useObservable(app.registrations);
  const palette = usePalette();
  const [view, setView] = useState<AdvertisementView>(initialView);
  const advertisement = app.scan.devices.find((device) => device.id === deviceId) ?? null;
  const apple = Platform.OS === 'ios';
  const raw = advertisement !== null && hasBytes(advertisement);
  const shown = raw ? view : 'decoded';
  const title =
    advertisement === null
      ? (app.registrations.device(deviceId)?.name ?? deviceId)
      : modelTitle(advertisement.localName, advertisement.model, app.registrations.device(advertisement.id)?.name ?? null);
  const now = Date.now();

  return (
    <ScrollView style={{ backgroundColor: palette.background }} contentContainerStyle={styles.content}>
      <Text style={[styles.subtitle, { color: palette.text }]} testID="advertisement-title" numberOfLines={1}>
        {title}
      </Text>
      {raw ? <Segments view={shown} onChange={setView} /> : null}
      {advertisement === null ? (
        <Body>The device is no longer advertising.</Body>
      ) : shown === 'raw' ? (
        <RawView sections={rawSections(advertisement.details)} text={rawText(advertisement.details)} />
      ) : (
        <>
          <Card>
            <Heading>Reception</Heading>
            <InfoRows rows={receptionRows(advertisement, now)} testPrefix="reception" />
          </Card>
          <Card>
            <Heading>Identity</Heading>
            <InfoRows rows={identityRows(advertisement, now, apple)} testPrefix="identity" />
          </Card>
          {fieldSections(advertisement, apple).map((section) => (
            <DecodedSection key={section.key} section={section} />
          ))}
        </>
      )}
    </ScrollView>
  );
}

/** The Decoded and Raw control. */
function Segments({ view, onChange }: { view: AdvertisementView; onChange: (view: AdvertisementView) => void }) {
  const palette = usePalette();
  const segment = (value: AdvertisementView, label: string) => {
    const selected = view === value;
    return (
      <Pressable
        accessibilityRole="tab"
        accessibilityState={{ selected }}
        onPress={() => onChange(value)}
        testID={`advertisement-${value}`}
        style={[styles.segment, selected ? { backgroundColor: palette.primary } : null]}
      >
        <Text style={[styles.segmentLabel, { color: selected ? palette.onPrimary : palette.text }]}>{label}</Text>
      </Pressable>
    );
  };
  return (
    <View style={[styles.segments, { borderColor: palette.primary }]} accessibilityRole="tablist">
      {segment('decoded', 'Decoded')}
      {segment('raw', 'Raw')}
    </View>
  );
}

/** A section title with the byte count on the right. */
function SectionHeader({ title, right }: { title: string; right: string | null }) {
  const palette = usePalette();
  return (
    <View style={styles.sectionHeader}>
      <Text style={[styles.sectionTitle, { color: palette.text }]}>{title}</Text>
      {right !== null ? <Caption>{right}</Caption> : null}
    </View>
  );
}

function DecodedSection({ section }: { section: FieldSection }) {
  return (
    <View style={styles.section} testID={`fields-${section.key}`}>
      <SectionHeader title={section.title} right={section.right} />
      {section.cards.map((card) => (
        <FieldCardView key={card.key} card={card} />
      ))}
    </View>
  );
}

/** A value on the left and its byte range on the right. */
function PartLine({ label, value, range, mono }: { label: string; value: string; range: string | null; mono?: boolean }) {
  const palette = usePalette();
  return (
    <View style={styles.partLine}>
      <Text style={[styles.partLabel, { color: palette.muted }]}>{label}</Text>
      <Text style={[styles.partValue, { color: palette.text }, mono ? { fontFamily: monoFont } : null]}>{value}</Text>
      {range !== null ? <Caption>{range}</Caption> : null}
    </View>
  );
}

function FieldCardView({ card }: { card: FieldCard }) {
  const palette = usePalette();
  const body = card.body;
  const mono = { fontFamily: monoFont, color: palette.text };
  return (
    <Card>
      <View style={styles.cardHeader}>
        <Text style={[styles.cardTitle, { color: palette.text }]}>{card.title}</Text>
        {card.right !== null ? <Caption>{card.right}</Caption> : null}
      </View>
      {body.kind === 'flags' ? (
        <>
          <Text style={mono}>{body.value}</Text>
          {body.lines.map((line) => (
            <Caption key={line}>{line}</Caption>
          ))}
        </>
      ) : body.kind === 'manufacturer' ? (
        <>
          <PartLine label="Company id" value={body.company.value} range={body.company.range} mono />
          <Text style={mono}>{body.rest}</Text>
        </>
      ) : body.kind === 'blueconnect' ? (
        <View style={styles.parts}>
          <PartLine label="Company id" value={body.company.value} range={body.company.range} mono />
          <PartLine label="Status" value={body.status.value} range={body.status.range} mono />
          <StatusBits byte={body.status.byte} />
          {body.status.lines.map((line) => (
            <View key={line.label} style={styles.partLine}>
              <Caption style={styles.bitLabel}>{line.label}</Caption>
              <Body>{line.value}</Body>
            </View>
          ))}
          <PartLine label="Format version" value={body.version.value} range={body.version.range} />
          {body.tokens.map((token) => (
            <View key={token.title} style={styles.token} testID={`token-${token.title.startsWith('Low') ? 'low' : 'high'}`}>
              <PartLine label={token.title} value="" range={token.range} />
              <Text style={mono}>Nonce {token.nonce}</Text>
              <Text style={mono}>Tag {token.tag}</Text>
              <View style={styles.verdict}>
                {token.matched ? <Ionicons name="checkmark" size={16} color={palette.success} /> : null}
                <Caption color={token.matched ? palette.success : undefined}>{token.verdict}</Caption>
              </View>
            </View>
          ))}
        </View>
      ) : body.kind === 'uuids' ? (
        body.uuids.map((uuid) => (
          <Text key={uuid} style={mono}>
            {uuid}
          </Text>
        ))
      ) : (
        <Text style={body.mono ? mono : { color: palette.text }}>{body.text}</Text>
      )}
    </Card>
  );
}

/** The status byte as eight cells, bit 7 on the left: the model bits, the reserved bits, and the two slot bits. */
function StatusBits({ byte }: { byte: number }) {
  const palette = usePalette();
  const bits = Array.from({ length: 8 }, (_, i) => 7 - i);
  return (
    <View style={styles.bits}>
      {bits.map((bit) => {
        const colours = bit >= 5 ? { backgroundColor: byteColours.status, color: onPastel } : bit >= 2 ? darkCell : { backgroundColor: byteColours.low, color: onPastel };
        return (
          <View key={bit} style={styles.bitColumn}>
            <Text style={[styles.bitIndex, { color: palette.muted }]}>{bit}</Text>
            <View style={[styles.bitCell, { backgroundColor: colours.backgroundColor }]}>
              <Text style={[styles.cellText, { color: colours.color }]}>{(byte >> bit) & 1}</Text>
            </View>
          </View>
        );
      })}
    </View>
  );
}

/**
 * The Raw view: one grid of the received bytes for each section, with its
 * legend, then Copy as hex, which puts `text` on the clipboard, and Share,
 * which passes it to the share sheet as a text file.
 */
function RawView({ sections, text }: { sections: readonly RawSection[]; text: string }) {
  const app = useApp();

  const copy = () => {
    Clipboard.setString(text);
    app.toasts.info('The advertisement bytes are on the clipboard.');
  };

  /**
   * Writes the text to a file in the cache directory and passes the file to
   * the platform's share sheet. The folder of the previous share is deleted
   * first, because nothing else removes it.
   */
  const share = async () => {
    try {
      const folder = new Directory(Paths.cache, 'advertisement');
      if (folder.exists) folder.delete();
      folder.create();
      const file = new File(folder, rawFileName(Date.now()));
      file.create();
      file.write(text);
      await Sharing.shareAsync(file.uri, { mimeType: 'text/plain', UTI: 'public.plain-text', dialogTitle: 'Advertisement' });
    } catch (e) {
      app.toasts.error(`The advertisement was not shared: ${describe(e)}`);
    }
  };

  return (
    <>
      {sections.map((section) => (
        <Card key={section.key} testID={`raw-${section.key}`}>
          <SectionHeader title={section.title} right={section.right} />
          <ByteGrid section={section} />
          <Legend section={section} />
        </Card>
      ))}
      <View style={styles.rawButtons}>
        <Button label="Copy as hex" onPress={copy} testID="raw-copy" />
        <Button label="Share" onPress={() => void share()} testID="raw-share" />
      </View>
    </>
  );
}

function cellStyle(kind: ByteKind) {
  if (kind === 'head') return { backgroundColor: darkCell.backgroundColor, borderWidth: 1, borderColor: '#79747E' };
  if (kind === 'unused') return { borderWidth: 1, borderStyle: 'dashed' as const, borderColor: '#49454F' };
  return { backgroundColor: byteColours[kind] };
}

function cellTextColour(kind: ByteKind): string {
  return kind === 'head' ? darkCell.color : onPastel;
}

/** Rows of eight cells, each row led by the offset of its first byte. */
function ByteGrid({ section }: { section: RawSection }) {
  const palette = usePalette();
  return (
    <View style={styles.grid}>
      {section.rows.map((row) => (
        <View key={row.offset} style={styles.gridRow}>
          <Text style={[styles.rowOffset, { color: palette.muted }]}>{row.offset}</Text>
          {Array.from({ length: 8 }, (_, i) => {
            const cell = row.cells[i];
            if (cell === undefined) return <View key={i} style={styles.cell} />;
            return (
              <View key={i} style={[styles.cell, cellStyle(cell.kind)]}>
                <Text style={[styles.cellText, { color: cellTextColour(cell.kind) }]}>{cell.hex}</Text>
              </View>
            );
          })}
        </View>
      ))}
    </View>
  );
}

function Legend({ section }: { section: RawSection }) {
  const palette = usePalette();
  return (
    <View style={styles.legend}>
      {section.legend.map((entry) => (
        <View key={`${entry.kind}${entry.label}`} style={styles.legendRow}>
          <View style={[styles.swatch, cellStyle(entry.kind)]} />
          <Text style={[styles.legendOffsets, { color: palette.muted }]}>{entry.offsets}</Text>
          <Text style={[styles.legendLabel, { color: palette.text }]}>{entry.label}</Text>
        </View>
      ))}
    </View>
  );
}

const styles = StyleSheet.create({
  content: { padding: 16, paddingBottom: 32 },
  subtitle: { fontSize: 18, fontWeight: '600', marginBottom: 12 },
  segments: { flexDirection: 'row', borderWidth: 1, borderRadius: 20, overflow: 'hidden', marginBottom: 16 },
  segment: { flex: 1, paddingVertical: 8, alignItems: 'center' },
  segmentLabel: { fontSize: 14, fontWeight: '600' },
  section: { marginTop: 8 },
  sectionHeader: { flexDirection: 'row', alignItems: 'baseline', justifyContent: 'space-between', marginBottom: 8 },
  sectionTitle: { fontSize: 16, fontWeight: '600' },
  cardHeader: { flexDirection: 'row', alignItems: 'baseline', justifyContent: 'space-between', marginBottom: 6 },
  cardTitle: { fontSize: 15, fontWeight: '600' },
  parts: { gap: 6 },
  partLine: { flexDirection: 'row', alignItems: 'baseline', gap: 8 },
  partLabel: { fontSize: 13, width: 112 },
  partValue: { flex: 1, fontSize: 14 },
  bitLabel: { width: 112 },
  token: { marginTop: 4, gap: 2 },
  verdict: { flexDirection: 'row', alignItems: 'center', gap: 4 },
  bits: { flexDirection: 'row', gap: 4, marginVertical: 4 },
  bitColumn: { flex: 1, alignItems: 'center', gap: 2 },
  bitIndex: { fontSize: 11 },
  bitCell: { alignSelf: 'stretch', height: 28, borderRadius: 6, alignItems: 'center', justifyContent: 'center' },
  grid: { gap: 4 },
  gridRow: { flexDirection: 'row', alignItems: 'center', gap: 4 },
  rowOffset: { width: 24, fontSize: 11, fontFamily: monoFont, textAlign: 'right', marginRight: 2 },
  cell: { flex: 1, height: 28, borderRadius: 6, alignItems: 'center', justifyContent: 'center' },
  cellText: { fontSize: 12, fontFamily: monoFont },
  legend: { marginTop: 12, gap: 4 },
  legendRow: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  swatch: { width: 14, height: 14, borderRadius: 4 },
  legendOffsets: { width: 64, fontSize: 12, fontFamily: monoFont },
  legendLabel: { flex: 1, fontSize: 13 },
  rawButtons: { flexDirection: 'row', gap: 8, marginTop: 4 },
});
