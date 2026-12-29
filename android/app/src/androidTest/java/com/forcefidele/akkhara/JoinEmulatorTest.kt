package com.forcefidele.akkhara

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** A word split by a stray space is joined (th is → this) without a system spell checker; two real words stay two. */
@RunWith(AndroidJUnit4::class)
class JoinEmulatorTest {
    @Test fun splitWordsJoin() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val ready = CountDownLatch(1)
        inst.runOnMainSync { Engine.start(inst.targetContext) { ready.countDown() } }
        assertTrue("engine starts", ready.await(120, TimeUnit.SECONDS))
        fun fix(before: String, applied: String? = null, appliedWord: String? = null): Pair<String, String>? {
            var reply = JSONObject()
            inst.runOnMainSync {
                Engine.supersede(1)
                reply = Engine.call("suggest", "before" to before, "language" to "english", "generation" to 1,
                    "applied" to applied, "appliedWord" to appliedWord)
            }
            return reply.optJSONObject("autocorrection")?.let { it.getString("word") to it.getString("correction") }
        }
        for (languages in listOf(listOf("en"), listOf("en", "fr"))) {
            inst.runOnMainSync { Engine.configure(Settings.json(inst.targetContext).put("latinLanguages", JSONArray(languages))) }
            // The correction trees build in the background after the engine starts.
            val deadline = System.currentTimeMillis() + 60_000
            while (fix("you tbjnk") == null && System.currentTimeMillis() < deadline) Thread.sleep(500)
            val wrong = mutableListOf<String>()
            fun check(expected: Pair<String, String>?, got: Pair<String, String>?, before: String) {
                if (got != expected) wrong += "$languages $before: $got, expected $expected"
            }
            check("th is" to "this", fix("I think th is"), "th is")
            check("pro lem" to "problem", fix("a big pro lem"), "pro lem")
            check("beau tiful" to "beautiful", fix("so beau tiful"), "beau tiful")
            // th was corrected to the before is was typed.
            check("the is" to "this", fix("I think the is", "I think the", "th"), "the (th) is")
            for (pair in listOf("some thing", "an ounce", "a lone", "akkhara keyboard", "need to", "the is")) {
                val got = fix("I saw $pair")
                if (got != null && ' ' in got.first && ' ' !in got.second) wrong += "$languages $pair joined: $got"
            }
            assertTrue(wrong.joinToString("\n"), wrong.isEmpty())
        }
    }
}
