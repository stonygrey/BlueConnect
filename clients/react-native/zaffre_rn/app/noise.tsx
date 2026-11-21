// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { SafeAreaView } from 'react-native-safe-area-context';

import { NoiseScreen } from '../src/ui/NoiseScreen';

export default function Noise() {
  return (
    <SafeAreaView style={{ flex: 1 }} edges={['top', 'left', 'right']}>
      <NoiseScreen />
    </SafeAreaView>
  );
}
