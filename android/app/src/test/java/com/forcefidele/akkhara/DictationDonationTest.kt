package com.forcefidele.akkhara

import android.app.Application
import java.io.File
import java.net.URLDecoder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], application = Application::class)
class DictationDonationTest {
    private val context get() = RuntimeEnvironment.getApplication()
    private val originalTransport = DictationDonation.transport
    private fun queue() = File(context.noBackupFilesDir, "donations")

    @Before fun setUp() {
        queue().deleteRecursively()
        DictationDonation.keyOverride = "test-key"
        Settings.prefs(context).edit().putBoolean(Settings.DONATE_DICTATIONS, true).commit()
    }

    @Test fun upgradeDiscardsQueuedAudioAndTextButKeepsDeletionCode() {
        DictationDonation.keyOverride = null
        val code = DictationDonation.speaker(context).take(8)
        queue().mkdirs()
        File(queue(), "pending.wav").writeText("audio")
        File(queue(), "pending.txt").writeText("transcript")
        assertFalse(DictationDonation.isOn(context))
        repeat(2) { DictationDonation.retire(context) }
        assertFalse(queue().exists())
        assertFalse(Settings.flag(context, Settings.DONATE_DICTATIONS))
        assertEquals(code, DictationDonation.deletionCode(context))
        assertFalse(Settings.flag(context, Settings.SYSTEM_SPELLING))
    }

    @After fun tearDown() {
        DictationDonation.transport = originalTransport
        DictationDonation.keyOverride = null
        Settings.prefs(context).edit().clear().commit()
        queue().deleteRecursively()
    }

    @Test fun confirmedReviewCorrectionUploadsWithoutAHostTextField() {
        val sent = CountDownLatch(1)
        var metadata: JSONObject? = null
        DictationDonation.transport = { _, key, header, audio ->
            assertEquals("test-key", key)
            assertEquals(32_044, audio.size)
            metadata = JSONObject(URLDecoder.decode(header, "UTF-8"))
            sent.countDown()
            503 // Keep the queue for inspection.
        }
        // No IME or InputConnection exists: confirmed review text alone is sufficient.
        DictationDonation.donate(context, listOf(
            HeardPhrase(FloatArray(16_000), "តើបងនៅទំនេរទេ"),
            HeardPhrase(FloatArray(16_000), "ខ្ញុំចង់សួរបងរឹងមួយ")
        ), "តើបងនៅទំនេរទេ ខ្ញុំចង់សួរបងរឿងមួយ")
        assertTrue("corrected phrase reaches the upload transport", sent.await(5, TimeUnit.SECONDS))
        assertEquals("ខ្ញុំចង់សួរបងរឿងមួយ", metadata!!.getString("text"))
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (System.nanoTime() < deadline &&
            !Diagnostics.file(context, Diagnostics.DICTATION).readText().contains("HTTP 503")) Thread.sleep(10)
        assertEquals(1, queue().listFiles { file -> file.extension == "wav" }!!.size)
        val log = Diagnostics.file(context, Diagnostics.DICTATION).readText()
        assertTrue(log.contains("donating 1 of 2 phrases (confirmed review text)"))
        assertTrue(log.contains("HTTP 503"))
    }
}
