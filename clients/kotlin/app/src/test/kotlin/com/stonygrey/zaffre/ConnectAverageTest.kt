// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre

import com.stonygrey.zaffre.domain.ConnectAverage
import org.junit.Assert.assertEquals
import org.junit.Test

/** [ConnectAverage], as `SoakLoop` uses it. */
class ConnectAverageTest {
    /**
     * A run of three cycles in which cycle 2 failed before its connection was
     * made. The loop adds no time for cycle 2, so the average is the mean of
     * cycles 1 and 3. An average weighted by the number of cycles gives
     * (100 × 2 + 200) / 3, about 133.3 ms.
     */
    @Test
    fun aConnectAfterAFailedCycleIsAveragedOverTheConnectsOnly() {
        val average = ConnectAverage().add(100.0).add(200.0)

        assertEquals(2, average.count)
        assertEquals(150.0, average.averageMs!!, 0.0)
    }
}
