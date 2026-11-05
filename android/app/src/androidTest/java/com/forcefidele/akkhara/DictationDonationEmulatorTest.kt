package com.forcefidele.akkhara

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.net.URLDecoder
import java.util.Collections

/** The donation queue against a stand-in transport: nothing is sent anywhere. */
@RunWith(AndroidJUnit4::class)
class DictationDonationEmulatorTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val sent = Collections.synchronizedList(mutableListOf<Triple<String, JSONObject, Int>>())   // key, meta, wav bytes
    private val before = Settings.prefs(context).getBoolean(Settings.DONATE_DICTATIONS, false)
    private fun clips() = java.io.File(context.noBackupFilesDir, "donations").listFiles().orEmpty().toList()

    @After fun restore() {
        DictationDonation.keyOverride = null
        Settings.prefs(context).edit().putBoolean(Settings.DONATE_DICTATIONS, before).commit()
        clips().forEach { it.delete() }
    }

    private fun waitFor(what: String, check: () -> Boolean) {
        val end = System.currentTimeMillis() + 10_000
        while (!check() && System.currentTimeMillis() < end) Thread.sleep(50)
        assertTrue(what, check())
    }

    @Test fun hiddenWithoutAKeyAndOffByDefault() {
        DictationDonation.keyOverride = ""
        assertFalse("this build has no DonationKey.txt", DictationDonation.isAvailable(context))
        assertFalse(DictationDonation.isOn(context))
        Settings.prefs(context).edit().putBoolean(Settings.DONATE_DICTATIONS, true).commit()
        assertFalse("the flag alone does nothing without a key", DictationDonation.isOn(context))
        DictationDonation.donate(context, listOf(HeardPhrase(FloatArray(16_000), "ក")), "ខ")
        assertTrue(clips().isEmpty())
    }

    @Test fun sendsOnlyTheCorrectedPhraseWithItsFixedText() {
        DictationDonation.keyOverride = "test-key"
        Settings.prefs(context).edit().putBoolean(Settings.DONATE_DICTATIONS, true).commit()
        DictationDonation.transport = { _, key, meta, audio ->
            sent += Triple(key, JSONObject(URLDecoder.decode(meta, "UTF-8")), audio.size); 200
        }
        val phrases = listOf(HeardPhrase(FloatArray(16_000), "តើបងនៅទំនេរទេ"), HeardPhrase(FloatArray(32_000), "ខ្ញុំចង់សួរបងរឹងមួយ"))
        DictationDonation.donate(context, phrases, "តើបងនៅទំនេរទេ ខ្ញុំចង់សួរបងរឿងមួយ")
        waitFor("one clip sent") { sent.size == 1 }
        val (key, meta, size) = sent[0]
        assertEquals("test-key", key)
        assertEquals("ខ្ញុំចង់សួរបងរឿងមួយ", meta.getString("text"))
        assertEquals("akkhara-app-1", meta.getString("consent"))
        assertEquals(DictationDonation.speaker(context), meta.getString("speaker"))
        assertEquals(44 + 64_000, size)
        assertEquals(2.0, meta.getDouble("dur"), 0.001)
        waitFor("sent clips are deleted") { clips().isEmpty() }
    }

    @Test fun aServerErrorKeepsTheClipAndTurningItOffDeletesIt() {
        DictationDonation.keyOverride = "test-key"
        val prefs = Settings.prefs(context)
        prefs.edit().putBoolean(Settings.DONATE_DICTATIONS, true).commit()
        var status = 503
        DictationDonation.transport = { _, _, _, _ -> sent += Triple("", JSONObject(), 0); status }
        DictationDonation.donate(context, listOf(HeardPhrase(FloatArray(16_000), "ខ្ញុំចង់សួរបងរឹងមួយ")), "ខ្ញុំចង់សួរបងរឿងមួយ")
        waitFor("tried once") { sent.size == 1 }
        Thread.sleep(300)
        assertEquals("a 5xx is kept to retry", 2, clips().size)   // the wav and its text
        prefs.edit().putBoolean(Settings.DONATE_DICTATIONS, false).commit()
        DictationDonation.send(context)
        waitFor("off drops the queue") { clips().isEmpty() }
        assertEquals("nothing sent while off", 1, sent.size)
    }
}
