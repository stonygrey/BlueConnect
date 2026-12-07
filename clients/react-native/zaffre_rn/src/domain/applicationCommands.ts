// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { create, fromBinary, toBinary } from '@bufbuild/protobuf';
import { BleTransportError, type SecurePeripheral } from '@stonygrey/blueconnect';

import {
  GetAdvertisingIntervalRequestSchema,
  GetTemperatureRequestSchema,
  RequestSchema,
  ResponseSchema,
  SetAdvertisingIntervalRequestSchema,
  type Request,
  type Response,
} from '../generated/application_pb';

/**
 * The application commands of `proto/application.proto`. Each function encodes
 * a `Request`, sends it with `SecurePeripheral.send`, and decodes the
 * `Response`. `send` throws a `CommandError` when the device answers a command
 * with a status other than OK.
 */

type Result = Response['result'];
type ResultOf<K extends NonNullable<Result['case']>> = Extract<Result, { case: K }>['value'];

/** Sends one application request and returns the result of the response, which must be of the kind `expected`. */
async function invoke<K extends NonNullable<Result['case']>>(peripheral: SecurePeripheral, op: Request['op'], expected: K): Promise<ResultOf<K>> {
  const reply = await peripheral.send(toBinary(RequestSchema, create(RequestSchema, { op })));
  let response: Response;
  try {
    response = fromBinary(ResponseSchema, reply);
  } catch (e) {
    throw new BleTransportError("The device's response is not an application response.", e);
  }
  if (response.result.case !== expected) {
    throw new BleTransportError(`The response carried ${response.result.case ?? 'nothing'} where ${expected} was expected.`);
  }
  return response.result.value as ResultOf<K>;
}

/** Reads the chip's temperature sensor, in degrees Celsius. Either tier may run it. */
export async function getTemperature(peripheral: SecurePeripheral): Promise<number> {
  return (await invoke(peripheral, { case: 'getTemperature', value: create(GetTemperatureRequestSchema) }, 'temperature')).celsius;
}

/** Reads the time between two of the device's advertisements, in milliseconds. High privilege. */
export async function getAdvertisingInterval(peripheral: SecurePeripheral): Promise<number> {
  return (await invoke(peripheral, { case: 'getAdvertisingInterval', value: create(GetAdvertisingIntervalRequestSchema) }, 'advertisingInterval')).intervalMs;
}

/**
 * Sets the time between two of the device's advertisements, from 20 to 2000
 * ms, and returns the interval the device stored. The device uses it the next
 * time it advertises. High privilege.
 */
export async function setAdvertisingInterval(peripheral: SecurePeripheral, intervalMs: number): Promise<number> {
  const op = { case: 'setAdvertisingInterval' as const, value: create(SetAdvertisingIntervalRequestSchema, { intervalMs }) };
  return (await invoke(peripheral, op, 'advertisingInterval')).intervalMs;
}
