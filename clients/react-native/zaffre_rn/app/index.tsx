// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { router } from 'expo-router';

import { ScanScreen } from '../src/ui/ScanScreen';

export default function Index() {
  return (
    <ScanScreen
      onSelect={() => router.push('/device')}
      onShowAdvertisement={(device, view) => router.push({ pathname: '/advertisement', params: { id: device.id, view } })}
    />
  );
}
