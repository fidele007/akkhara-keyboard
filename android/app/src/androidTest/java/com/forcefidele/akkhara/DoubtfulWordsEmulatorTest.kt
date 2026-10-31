package com.forcefidele.akkhara

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** The shared Swift corrector, called as the keyboard's dictation review calls it. */
@RunWith(AndroidJUnit4::class)
class DoubtfulWordsEmulatorTest {
    private fun doubts(text: String, unsure: JSONArray = JSONArray()): List<Pair<IntRange, List<String>>> {
        val inst = InstrumentationRegistry.getInstrumentation()
        val ready = CountDownLatch(1)
        inst.runOnMainSync { Engine.start(inst.targetContext) { ready.countDown() } }
        assertTrue("engine starts", ready.await(120, TimeUnit.SECONDS))
        var found = JSONArray()
        inst.runOnMainSync { found = Engine.call("doubtful", "text" to text, "unsure" to unsure).getJSONArray("doubts") }
        return List(found.length()) {
            val d = found.getJSONObject(it)
            (d.getInt("location") until d.getInt("location") + d.getInt("length")) to d.getJSONArray("alternatives").strings()
        }
    }

    /** The corrector builds its word trees in the background after the engine starts; empty until then. */
    private fun doubtsOnceBuilt(text: String, unsure: JSONArray = JSONArray()): List<Pair<IntRange, List<String>>> {
        val end = System.currentTimeMillis() + 90_000
        var found = doubts(text, unsure)
        while (found.isEmpty() && System.currentTimeMillis() < end) { Thread.sleep(1_000); found = doubts(text, unsure) }
        return found
    }

    @Test fun flagsAMisspelledWordAndOffersTheRightOne() {
        val text = "ខ្ញុំទៅសាលារៀនជូនកើលហើយ"
        val found = doubtsOnceBuilt(text)
        println("DOUBTS $found")
        val hit = found.firstOrNull { text.substring(it.first.first, it.first.last + 1) == "ជូនកើល" }
        assertNotNull("ជូនកើល must be doubted: $found", hit)
        assertTrue("ជួនកាល offered: ${hit!!.second}", "ជួនកាល" in hit.second)
    }

    @Test fun cleanTextHasNoDoubts() {
        doubtsOnceBuilt("ខ្ញុំទៅសាលារៀនជូនកើលហើយ")   // trees are built
        assertTrue(doubts("ខ្ញុំទៅសាលារៀនហើយ").isEmpty())
    }

    @Test fun unsureCharactersAreDoubtedEvenInRealWords() {
        val text = "ខ្ញុំទៅសាលារៀនហើយ"
        val at = text.indexOf("ហើយ")
        val found = doubtsOnceBuilt(text, JSONArray().put(JSONArray().put(at).put(1)))
        assertTrue("unsure spot at $at flagged: $found", found.any { at in it.first })
    }
}
