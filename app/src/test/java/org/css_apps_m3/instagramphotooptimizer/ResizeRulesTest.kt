package org.css_apps_m3.instagramphotooptimizer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ResizeRulesTest {
    @Test
    fun shrinkingKeepsAspectRatio() {
        var size: Pair<Int, Int>? = 1440 to 754
        while (size != null) {
            assertEquals(1440.0 / 754, size.first.toDouble() / size.second, 0.01)
            size = nextSmallerSize(size.first, size.second)
        }
    }

    @Test
    fun shrinkingStopsAtMinimum() = assertNull(nextSmallerSize(1080, 610))

    @Test
    fun antiAliasingLevelChangesSmoothing() {
        assertEquals(listOf(0, 1, 2, 3), (0..3).map { antiAliasingRadius(4f, it) })
        assertEquals(listOf(0, 0, 0, 1), (0..3).map { antiAliasingRadius(2f, it) })
        assertEquals(listOf(0, 0, 0, 0), (0..3).map { antiAliasingRadius(1f, it) })
    }
}
