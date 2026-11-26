// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.abstractions

/**
 * An optional ability of a peripheral, apart from [BlePeripheral]: the platform
 * lets the app request a short connection interval. A caller tests for it with
 * `peripheral as? ThroughputControl`.
 */
interface ThroughputControl {
    /**
     * Requests the shortest connection interval the platform grants, for a
     * transfer of many messages. The request lasts until the connection closes.
     */
    fun requestHighThroughput()
}
