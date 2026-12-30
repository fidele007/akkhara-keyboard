package com.forcefidele.akkhara

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Brand names stay Latin after Khmer, with the Khmer still in the bar; place names keep converting. */
@RunWith(AndroidJUnit4::class)
class BrandNamesEmulatorTest {
    @Test fun brandNamesStayLatinAfterKhmer() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val ready = CountDownLatch(1)
        inst.runOnMainSync { Engine.start(inst.targetContext) { ready.countDown() } }
        assertTrue("engine starts", ready.await(120, TimeUnit.SECONDS))
        // Roman → Khmer is off by default on Android.
        inst.runOnMainSync { Engine.configure(Settings.json(inst.targetContext).put("romanCorrection", true)) }
        fun suggest(word: String, before: String = "ខ្ញុំទៅ"): JSONObject {
            var reply = JSONObject()
            inst.runOnMainSync {
                Engine.supersede(1)
                reply = Engine.call("suggest", "before" to before + word, "language" to "english", "generation" to 1)
            }
            return reply
        }
        // The correction trees build in the background after the engine starts.
        val deadline = System.currentTimeMillis() + 60_000
        var japan = suggest("japan")
        while (japan.optJSONObject("autocorrection") == null && System.currentTimeMillis() < deadline) {
            Thread.sleep(500)
            japan = suggest("japan")
        }
        assertEquals(japan.toString(), "ជប៉ុន", japan.optJSONObject("autocorrection")?.optString("correction"))
        for ((word, khmer) in listOf("disney" to "ឌីស្នី", "google" to "ហ្គូហ្គល", "toyota" to "តូយ៉ូតា")) {
            val reply = suggest(word)
            println("BRAND $word $reply")
            val fix = reply.optJSONObject("autocorrection")?.optString("correction").orEmpty()
            assertFalse(reply.toString(), fix.any { it in '\u1780'..'\u17FF' })
            assertTrue(reply.toString(), khmer in reply.getJSONArray("bar").strings())
        }
        // te converts by the sentence, past its suggestion-only spelling of តែ (RomanRanker.aliasCommitMargin).
        for (before in listOf("កុំឆ្លើយថា", "ខ្ញុំមិនទៅ")) {
            val reply = suggest("te", before)
            assertEquals(reply.toString(), "ទេ", reply.optJSONObject("autocorrection")?.optString("correction"))
        }
    }
}
