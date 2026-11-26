// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { SafeAreaView } from 'react-native-safe-area-context';

import { ToolsScreen } from '../src/ui/ToolsScreen';

export default function Tools() {
  return (
    <SafeAreaView style={{ flex: 1 }} edges={['top', 'left', 'right']}>
      <ToolsScreen />
    </SafeAreaView>
  );
}
