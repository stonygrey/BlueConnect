// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { useLocalSearchParams } from 'expo-router';

import { AdvertisementScreen } from '../src/ui/AdvertisementScreen';

/**
 * The Advertisement page. The `id` parameter is the id of the device the page
 * shows, and the `view` parameter is `raw` when the page opens on the Raw view.
 */
export default function Advertisement() {
  const { id, view } = useLocalSearchParams<{ id?: string; view?: string }>();
  return <AdvertisementScreen deviceId={id ?? ''} initialView={view === 'raw' ? 'raw' : 'decoded'} />;
}
