// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { SafeAreaView } from 'react-native-safe-area-context';

import { CommandsScreen } from '../src/ui/CommandsScreen';

export default function High() {
  return (
    <SafeAreaView style={{ flex: 1 }} edges={['top', 'left', 'right']}>
      <CommandsScreen tier="high" />
    </SafeAreaView>
  );
}
