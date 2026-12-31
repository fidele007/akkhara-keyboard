package com.forcefidele.akkhara

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Roman words Space left in Latin are offered as the Khmer they spell together, and a pick teaches each word. */
@RunWith(AndroidJUnit4::class)
class RomanRunEmulatorTest {
    @Test fun leftoverRomanWordsAreOfferedTogether() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val ready = CountDownLatch(1)
        inst.runOnMainSync { Engine.start(inst.targetContext) { ready.countDown() } }
        assertTrue("engine starts", ready.await(120, TimeUnit.SECONDS))
        inst.runOnMainSync { Engine.configure(Settings.json(inst.targetContext)) }
        fun call(op: String, vararg fields: Pair<String, Any?>): JSONObject {
            var reply = JSONObject()
            inst.runOnMainSync {
                Engine.supersede(1)
                reply = Engine.call(op, "language" to "english", "generation" to 1, *fields)
            }
            return reply
        }
        fun bar(before: String) = call("suggest", "before" to before).getJSONArray("bar").strings()
        // A run learned as one word by an earlier failure would hide this one.
        call("removeLearned", "words" to org.json.JSONArray(listOf("អ្នកទៅ", "tov")))
        // The correction trees build in the background after the engine starts.
        val deadline = System.currentTimeMillis() + 60_000
        while ("អ្នកទៅ" !in bar("ខ្ញុំneak tov") && System.currentTimeMillis() < deadline) Thread.sleep(500)

        // Behind tov and the ទៅ Space would turn it into.
        assertEquals("អ្នកទៅ", bar("ខ្ញុំneak tov")[2])
        // Typed on a word at a time, as on the keyboard.
        val romans = "ta neak chong tov na neak".split(" ")
        for (count in 2..romans.size) {
            val start = System.nanoTime()
            val words = bar(romans.take(count).joinToString(" "))
            println("RUN of $count: ${(System.nanoTime() - start) / 1_000_000} ms $words")
        }
        val long = bar("ta neak tov na")
        assertEquals("ថាអ្នកទៅណា", long[1])
        assertFalse("អ្នកទៅ" in bar("ខ្ញុំneak, tov"))

        // Kept since it was last offered: no longer part of a run.
        call("keep", "word" to "tov")
        assertFalse("tov was kept", "អ្នកទៅ" in bar("ខ្ញុំneak tov"))
        call("removeLearned", "words" to org.json.JSONArray(listOf("tov")))

        // learns = false: the test leaves nothing in the user's learned words but the picks' spellings.
        val pick = call("pick", "before" to "ខ្ញុំneak tov", "word" to "អ្នកទៅ", "areNextWords" to false, "learns" to false)
        assertEquals(pick.toString(), "neak tov".length, pick.getInt("replacing"))
        assertEquals("អ្នកទៅ", pick.getString("insertion"))
        assertEquals("ទៅ", pick.getJSONObject("next").getString("prevTwo"))
        assertFalse("the phrase was learned for tov", "អ្នកទៅ" in bar("tov"))
    }
}
