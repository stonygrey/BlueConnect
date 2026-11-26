// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Ionicons from '@expo/vector-icons/Ionicons';
import { Tabs, router } from 'expo-router';
import { StatusBar } from 'expo-status-bar';
import { View, type ColorValue } from 'react-native';

import type { PairedDevice } from '../src/data/pairingRepository';
import { AppProvider } from '../src/state/container';
import { ToastHost } from '../src/ui/ToastHost';
import { usePalette } from '../src/ui/theme';

/**
 * The app opens on the commands of the paired device it last worked with.
 * With no such device it stays on the device list.
 */
function openRestored(device: PairedDevice | null): void {
  if (device?.high) {
    router.navigate('/high');
  } else if (device?.low) {
    router.navigate('/low');
  }
}

/**
 * The five tabs: Devices, Noise, High, Low, and Tools. Every tab opens with no
 * device selected, and its buttons are disabled until one is. Toasts overlay
 * every tab.
 */
export default function RootLayout() {
  const palette = usePalette();
  const icon = (name: keyof typeof Ionicons.glyphMap) =>
    function TabIcon({ color, size }: { color: ColorValue; size: number }) {
      return <Ionicons name={name} color={color} size={size} />;
    };
  return (
    <AppProvider onRestored={openRestored}>
      <View style={{ flex: 1 }}>
        <Tabs screenOptions={{ headerShown: false, tabBarActiveTintColor: palette.primary }}>
          <Tabs.Screen name="index" options={{ title: 'Devices', tabBarButtonTestID: 'tab-devices', tabBarIcon: icon('bluetooth') }} />
          <Tabs.Screen name="noise" options={{ title: 'Noise', tabBarButtonTestID: 'tab-noise', tabBarIcon: icon('lock-closed') }} />
          <Tabs.Screen name="high" options={{ title: 'High', tabBarButtonTestID: 'tab-high', tabBarIcon: icon('arrow-up') }} />
          <Tabs.Screen name="low" options={{ title: 'Low', tabBarButtonTestID: 'tab-low', tabBarIcon: icon('arrow-down') }} />
          <Tabs.Screen name="tools" options={{ title: 'Tools', tabBarButtonTestID: 'tab-tools', tabBarIcon: icon('construct') }} />
        </Tabs>
        <ToastHost />
      </View>
      <StatusBar style="auto" />
    </AppProvider>
  );
}
