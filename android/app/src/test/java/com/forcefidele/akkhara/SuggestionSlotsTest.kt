package com.forcefidele.akkhara

import org.junit.Assert.assertEquals
import org.junit.Test

class SuggestionSlotsTest {
    private fun widths(vararg natural: Float) = SuggestionBar.slotWidths(natural.toList(), 300f, 20f)

    @Test fun shortWordsShareTheBarEqually() = assertEquals(listOf(100f, 100f, 100f), widths(40f, 90f, 100f))

    @Test fun aLongWordTakesTheSpareRoom() {
        assertEquals(listOf(70f, 160f, 70f), widths(50f, 160f, 60f))
        // The neighbour keeps what it needs too.
        assertEquals(listOf(90f, 160f, 50f), widths(90f, 160f, 40f))
        assertEquals(listOf(100f, 200f, 0f), widths(100f, 200f, 0f))
    }

    @Test fun wordsTooLongTogetherShrinkAlike() {
        // 480 of text in 260.
        val (a, b) = widths(140f, 380f)
        assertEquals(300f, a + b, .01f)
        assertEquals((a - 20) / 120, (b - 20) / 360, .001f)
    }
}
