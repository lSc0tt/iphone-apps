package com.loganscott.gigbook

import com.loganscott.gigbook.logic.StageLights
import org.junit.Assert.assertEquals
import org.junit.Test

/** The same numbers as CoreTests/StageLightsTests.swift and the web's test/stage.test.ts. */
class StageLightsTest {
    private fun check(seed: String, expected: List<List<Number>>) {
        val got = StageLights.lights(seed)
        assertEquals(seed, expected.size, got.size)
        got.zip(expected).forEach { (g, e) ->
            assertEquals(seed, e[0].toDouble(), g.x, 1e-6)
            assertEquals(seed, e[1].toDouble(), g.y, 1e-6)
            assertEquals(seed, e[2].toDouble(), g.radius, 1e-6)
            assertEquals(seed, e[3].toLong(), g.color)
            assertEquals(seed, e[4].toDouble(), g.opacity, 1e-9)
        }
    }

    @Test fun matchesTheOtherApps() {
        check("Neon Avenue (Demo)", listOf(listOf(0.320911, 0.108648, 0.69759, 0xFF2E93L, 0.9), listOf(0.630345, 0.457776, 0.483926, 0xFF6FB5L, 0.7),
            listOf(0.57424, 0.943324, 0.426839, 0x00E5FFL, 0.55)))
        check("Night Shift Records (Demo)", listOf(listOf(0.332643, 0.322522, 0.748853, 0xFF6FB5L, 0.9), listOf(0.587752, 0.509405, 0.558891, 0xFF6FB5L, 0.7)))
        check("", listOf(listOf(0.23219, 0.158551, 0.716747, 0xFF1FD2L, 0.9), listOf(0.56014, 0.370864, 0.656286, 0xFF2E93L, 0.7),
            listOf(0.312467, 0.922796, 0.508517, 0x00E5FFL, 0.55)))
    }

    @Test fun caseAndSpacesDontMatter() {
        assertEquals(StageLights.lights("Neon Avenue (Demo)"), StageLights.lights("  NEON avenue (demo) "))
    }
}
