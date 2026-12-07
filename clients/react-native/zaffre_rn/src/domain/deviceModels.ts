// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { BlueConnectConstants, ProductConstants } from '@stonygrey/blueconnect';

import type { Tier } from '../data/registrationRepository';

/*
 * The meaning this app gives to the model code of an advertisement
 * (`Advertisement.model`): the kit's name. The codes are the values of
 * `CONFIG_BLUECONNECT_MODEL` in `firmware/noise/boards`, and the names are in
 * `models` in lib/product.json.
 */

/** The kit's name, or null for a code the table does not list. */
export function modelName(model: number): string | null {
  return ProductConstants.models[model] ?? null;
}

/**
 * The name a device list shows: the product's name, the kit's name when the
 * table lists the model, and the serial number when the device advertises
 * it, with a colon and a space between them, as in "<name>: nRF7002: 1234". A name that
 * does not begin with the product's name is returned as it is.
 */
export function modelTitle(advertised: string, model: number, recorded: string | null = null): string {
  const product = BlueConnectConstants.anonymousDeviceName;
  // A device that has a slot pinned advertises its serial number only in
  // registration mode, so the name in the app's record of the device gives the
  // serial number at other times.
  const name = advertised === product ? (recorded ?? advertised) : advertised;
  if (name !== product && !name.startsWith(`${product} `)) return name;
  const serialNumber = name.slice(product.length).trim();
  return [product, ProductConstants.models[model] ?? '', serialNumber].filter((part) => part.length > 0).join(': ');
}

/**
 * The button that confirms a registration in the tier: "the first button" for low
 * and "the second button" for high. The kits label their buttons differently
 * (the nRF54L15 DK numbers them from 0), so the app names a button by its
 * position.
 */
export function confirmButton(tier: Tier): string {
  return tier === 'low' ? 'the first button' : 'the second button';
}
