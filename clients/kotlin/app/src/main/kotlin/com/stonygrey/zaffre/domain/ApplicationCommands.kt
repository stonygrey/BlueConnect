// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import application.Application
import com.google.protobuf.InvalidProtocolBufferException
import com.stonygrey.blueconnect.abstractions.BleTransportException
import com.stonygrey.blueconnect.link.SecurePeripheral

// The application commands of proto/application.proto. Each function encodes
// an Application.Request, sends it with SecurePeripheral.send, and decodes the
// Application.Response. send throws a CommandException when the device
// answers a command with a status other than OK.

/** Reads the chip's temperature sensor, in degrees Celsius. Either tier may run it. */
suspend fun SecurePeripheral.getTemperature(): Double =
    invoke(request { getTemperature = Application.GetTemperatureRequest.getDefaultInstance() }, Application.Response.ResultCase.TEMPERATURE)
        .temperature.celsius

/** Reads the time between two of the device's advertisements, in milliseconds. High privilege. */
suspend fun SecurePeripheral.getAdvertisingInterval(): Int =
    invoke(request { getAdvertisingInterval = Application.GetAdvertisingIntervalRequest.getDefaultInstance() }, Application.Response.ResultCase.ADVERTISING_INTERVAL)
        .advertisingInterval.intervalMs

/**
 * Sets the time between two of the device's advertisements, from 20 to 2000
 * ms, and returns the interval the device stored. The device uses it the next
 * time it advertises. High privilege.
 */
suspend fun SecurePeripheral.setAdvertisingInterval(milliseconds: Int): Int =
    invoke(
        request { setAdvertisingInterval = Application.SetAdvertisingIntervalRequest.newBuilder().setIntervalMs(milliseconds).build() },
        Application.Response.ResultCase.ADVERTISING_INTERVAL,
    ).advertisingInterval.intervalMs

private inline fun request(block: Application.Request.Builder.() -> Unit): Application.Request =
    Application.Request.newBuilder().apply(block).build()

/** Sends one application request and returns the response, which must carry [expected]. */
private suspend fun SecurePeripheral.invoke(request: Application.Request, expected: Application.Response.ResultCase): Application.Response {
    val response =
        try {
            Application.Response.parseFrom(send(request.toByteArray()))
        } catch (e: InvalidProtocolBufferException) {
            throw BleTransportException("The device's response is not an application response.", e)
        }
    if (response.resultCase != expected) {
        throw BleTransportException("The response carried ${response.resultCase} where $expected was expected.")
    }
    return response
}
