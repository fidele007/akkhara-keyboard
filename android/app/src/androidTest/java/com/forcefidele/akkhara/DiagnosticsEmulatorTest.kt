package com.forcefidele.akkhara

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** The recorded-corrections log (the shared TypingLog), the timing log and the traces, through the real engine. */
@RunWith(AndroidJUnit4::class)
class DiagnosticsEmulatorTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context = inst.targetContext

    @After fun clean() {
        listOf(Diagnostics.TYPING, Diagnostics.TIMING, Diagnostics.DICTATION, Diagnostics.SWIPE).forEach { Diagnostics.clear(context, it) }
        call(JSONObject().put("op", "timing").put("on", false))
    }

    private fun startEngine() {
        val ready = CountDownLatch(1)
        inst.runOnMainSync { Engine.start(context) { ready.countDown() } }
        assertTrue("engine starts", ready.await(120, TimeUnit.SECONDS))
    }

    private fun call(request: JSONObject): JSONObject { var out = JSONObject(); inst.runOnMainSync { out = Engine.call(request) }; return out }

    private fun events() = Diagnostics.lines(context, Diagnostics.TYPING).reversed().map { JSONObject(it) }

    @Test fun recordsWhatTheUserDoesWithCorrectionsOnlyWhenAsked() {
        startEngine()
        Diagnostics.clear(context, Diagnostics.TYPING)
        fun autocorrect(log: Boolean) = call(JSONObject().put("op", "autocorrect").put("before", "I saw teh").put("pendingWord", "teh")
            .put("pendingCorrection", "the").put("text", " ").apply { if (log) put("log", true) })
        autocorrect(false)
        assertEquals("nothing recorded unless asked", 0, Diagnostics.recordedCorrections(context))
        autocorrect(true)
        call(JSONObject().put("op", "logCorrection").put("log", true).put("kind", "applied").put("typed", "wrold").put("correction", "world")
            .put("before", "hello wrold").put("asYouType", true))
        call(JSONObject().put("op", "logCorrection").put("log", true).put("kind", "applied").put("typed", "same").put("correction", "same").put("before", "same"))
        val all = events()
        assertEquals("the unchanged one isn't an event: $all", 2, all.size)
        assertEquals(2, Diagnostics.recordedCorrections(context))
        val first = all[0]
        assertEquals("applied", first.getString("kind")); assertEquals("latin", first.getString("language"))
        assertEquals("teh", first.getString("typed")); assertEquals("the", first.getString("correction"))
        assertEquals("teh", first.getString("run")); assertEquals("I", first.getString("prevOne")); assertEquals("saw", first.getString("prevTwo"))   // prevTwo is the nearer word
        assertFalse(first.getBoolean("asYouType"))
        assertTrue("ISO time ${first.getString("time")}", first.getString("time").matches(Regex("\\d{4}-\\d\\d-\\d\\dT.*Z")))
        assertTrue(all[1].getBoolean("asYouType"))
        // The user keeps what they typed over the correction: declined, via the bar's pick.
        call(JSONObject().put("op", "pick").put("before", "I saw teh").put("word", "teh").put("pendingWord", "teh")
            .put("pendingCorrection", "the").put("log", true).put("areNextWords", false).put("learns", false))
        assertEquals("declined", events().last().getString("kind"))
    }

    @Test fun timingLinesAreWrittenOnlyWhileOn() {
        startEngine()
        var generation = 100L
        fun typeSomething() {
            generation++
            inst.runOnMainSync { Engine.supersede(generation) }
            call(JSONObject().put("op", "suggest").put("before", "I saw teh").put("language", "english").put("generation", generation)
                .put("correctable", true).put("midWord", false))
        }
        Diagnostics.clear(context, Diagnostics.TIMING)
        typeSomething()
        assertFalse("nothing while off", Diagnostics.exists(context, Diagnostics.TIMING))
        call(JSONObject().put("op", "timing").put("on", true))
        typeSomething()
        val lines = Diagnostics.lines(context, Diagnostics.TIMING)
        assertTrue("timing lines: $lines", lines.any { "stage" in it && "ms" in it })
        call(JSONObject().put("op", "timing").put("on", false))
        val count = lines.size
        typeSomething()
        assertEquals("off again", count, Diagnostics.lines(context, Diagnostics.TIMING).size)
    }

    @Test fun theTracesKeepTheirNewestLinesOnly() {
        repeat(250) { Diagnostics.swipe(context, "swipe $it") }
        val swipes = Diagnostics.lines(context, Diagnostics.SWIPE)
        assertEquals(200, swipes.size)
        assertTrue(swipes.first().endsWith("swipe 249"))
        Diagnostics.dictation(context, "keyboard", "listening")
        assertTrue(Diagnostics.lines(context, Diagnostics.DICTATION).single().endsWith("keyboard listening"))
    }
}
