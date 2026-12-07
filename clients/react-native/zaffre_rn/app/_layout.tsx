// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import {
  DarkTheme,
  DefaultTheme,
  Stack,
  ThemeProvider,
  router,
} from "expo-router";
import { StatusBar } from "expo-status-bar";
import { View, useColorScheme } from "react-native";

import type { RegisteredDevice } from "../src/data/registrationRepository";
import { AppProvider } from "../src/state/container";
import { ToastHost } from "../src/ui/ToastHost";
import { usePalette } from "../src/ui/theme";

/**
 * The app opens on the page of the registered device it last worked with. With no
 * such device it stays on the device list.
 */
function openRestored(device: RegisteredDevice | null): void {
  if (device !== null) router.push("/device");
}

/**
 * The app's pages, as a stack. The device list is the first page. A tap on a
 * device pushes its page, which lists five sections: Security, Commands,
 * Firmware, MCUmgr, and Soak test. Each section is a page pushed on top of
 * that. The Advertisement page is pushed from an expanded row of the device
 * list. Toasts overlay every page.
 *
 * The back button shows no label. A label is the previous page's title, and
 * iOS draws it beside the new title while one page replaces another, which
 * shows the same word twice.
 *
 * The stack paints its container in the navigation theme's background colour,
 * and the container shows while one page replaces another. Without a theme
 * that colour is the light one, which shows as a flash in dark mode, so the
 * theme is given the palette's colours.
 */
export default function RootLayout() {
  const palette = usePalette();
  const base = useColorScheme() === "dark" ? DarkTheme : DefaultTheme;
  const theme = {
    ...base,
    colors: {
      ...base.colors,
      primary: palette.primary,
      background: palette.background,
      card: palette.card,
      text: palette.text,
      border: palette.border,
    },
  };
  return (
    <AppProvider onRestored={openRestored}>
      <ThemeProvider value={theme}>
        <View style={{ flex: 1 }}>
          <Stack
            screenOptions={{
              headerTintColor: palette.primary,
              headerStyle: { backgroundColor: palette.card },
              headerTitleStyle: { color: palette.text },
              contentStyle: { backgroundColor: palette.background },
            headerBackButtonDisplayMode: 'minimal',
            }}
          >
            <Stack.Screen name="index" options={{ title: "Devices" }} />
            <Stack.Screen name="device" options={{ title: "Device" }} />
            <Stack.Screen name="security" options={{ title: "Security" }} />
            <Stack.Screen name="commands" options={{ title: "Commands" }} />
            <Stack.Screen name="firmware" options={{ title: "Firmware" }} />
            <Stack.Screen name="mcumgr" options={{ title: "MCUmgr" }} />
            <Stack.Screen name="command" options={{ title: "MCUmgr" }} />
            <Stack.Screen name="soak" options={{ title: "Soak test" }} />
            <Stack.Screen name="advertisement" options={{ title: "Advertisement" }} />
          </Stack>
          <ToastHost />
        </View>
      </ThemeProvider>
      <StatusBar style="auto" />
    </AppProvider>
  );
}
