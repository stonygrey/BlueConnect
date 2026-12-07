// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { Stack, useLocalSearchParams } from 'expo-router';

import { McuMgrCommandScreen } from '../src/ui/McuMgrScreen';

/** One MCUmgr command's page. The route's parameters name the command. */
export default function Command() {
  const { group, name } = useLocalSearchParams<{ group: string; name: string }>();
  return (
    <>
      <Stack.Screen options={{ title: `${group} ${name}` }} />
      <McuMgrCommandScreen group={group} name={name} />
    </>
  );
}
