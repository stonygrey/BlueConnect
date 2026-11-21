// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { SafeAreaView } from 'react-native-safe-area-context';

import { LoopScreen } from '../src/ui/LoopScreen';

export default function Loop() {
  return (
    <SafeAreaView style={{ flex: 1 }} edges={['top', 'left', 'right']}>
      <LoopScreen />
    </SafeAreaView>
  );
}
