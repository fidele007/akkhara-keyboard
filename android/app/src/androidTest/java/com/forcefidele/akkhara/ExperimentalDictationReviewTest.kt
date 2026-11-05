package com.forcefidele.akkhara

import android.content.Intent
import android.content.ContentValues
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.SystemClock
import android.provider.MediaStore
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Exercises the actual Swift JNI beam, language model and native review widgets. */
@RunWith(AndroidJUnit4::class)
class ExperimentalDictationReviewTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private fun descendants(view: View): List<View> = listOf(view) +
        if (view is ViewGroup) (0 until view.childCount).flatMap { descendants(view.getChildAt(it)) } else emptyList()

    @Test fun nativeGateOnlyOffersChoicesAndReviewCanRestoreTheOriginal() {
        val context = inst.targetContext
        val previous = Settings.flag(context, Settings.EXPERIMENTAL_DICTATION_SUGGESTIONS)
        Settings.prefs(context).edit().putBoolean(Settings.EXPERIMENTAL_DICTATION_SUGGESTIONS, true).commit()
        val activity = inst.startActivitySync(Intent(context, SettingsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        try {
            val ready = CountDownLatch(1)
            inst.runOnMainSync { L10n.khmer = false; Engine.start(context) { ready.countDown() } }
            assertTrue("Native engine ready", ready.await(30, TimeUnit.SECONDS))
            val beam = Engine.reviewBeam(arrayOf(floatArrayOf(0f, 8f), floatArrayOf(8f, 0f), floatArrayOf(0f, 8f)), listOf("", "ក"))!!
            assertEquals("កក", beam.getString("text"))
            assertEquals(2, beam.getJSONArray("tokens").length())
            val fixture = JSONObject(inst.context.assets.open("experimental-review.json").bufferedReader().readText())
            val text = fixture.getString("text")
            var found = JSONArray()
            var diagnostic = ""
            val deadline = SystemClock.uptimeMillis() + 15_000
            while (found.length() == 0 && SystemClock.uptimeMillis() < deadline) {
                inst.runOnMainSync {
                    Engine.call("configure", "settings" to Settings.json(context))
                    val response = Engine.call("doubtful", "text" to text,
                        "reviewEvidence" to fixture.getJSONArray("evidence"))
                    diagnostic = response.toString()
                    val doubts = response.getJSONArray("doubts")
                    found = JSONArray().apply { for (i in 0 until doubts.length()) {
                        val doubt = doubts.getJSONObject(i)
                        if (doubt.optString("source") == "experimental") put(doubt)
                    } }
                }
                if (found.length() == 0) SystemClock.sleep(100)
            }
            assertTrue("The real Khmer model must offer the fixture's experimental correction: $diagnostic", found.length() > 0)
            val doubts = List(found.length()) { i -> found.getJSONObject(i).let { d ->
                Doubt(d.getInt("location"), d.getInt("location") + d.getInt("length"), d.getJSONArray("alternatives").strings())
            } }
            println("NATIVE EXPERIMENTAL $found")
            val proposed = doubts.first().let { text.replaceRange(it.start, it.end, it.alternatives.first()) }
            assertEquals("The range and replacement must reconstruct the expected reading: $found", fixture.getString("expected"), proposed)
            var inserted: String? = null
            for (night in listOf(false, true)) {
                lateinit var review: DictationReview
                var background = 0
                inst.runOnMainSync {
                    val config = Configuration(activity.resources.configuration).apply {
                        uiMode = (uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or
                            if (night) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO
                    }
                    val themed = activity.createConfigurationContext(config)
                    assertEquals(night, isDark(themed))
                    background = KeyColours(themed).plate
                    review = DictationReview(themed, text, {}, { inserted = it }, {}, doubts = doubts)
                    activity.setContentView(review)
                    assertEquals(text, review.editor.text.toString())
                    assertNull(inserted)
                    review.tapAt(doubts.first().start)
                }
                inst.waitForIdleSync()
                val file = File(context.getExternalFilesDir("review-suggestions"), if (night) "dark.png" else "light.png")
                inst.runOnMainSync {
                    val bitmap = Bitmap.createBitmap(review.width, review.height, Bitmap.Config.ARGB_8888)
                    review.draw(Canvas(bitmap))
                    assertEquals(background, bitmap.getPixel(bitmap.width - 1, bitmap.height - 1))
                    file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                    bitmap.recycle()
                }
                // AGP uninstalls the test app afterwards; shared test images
                // survive that cleanup so they can be pulled for visual QA.
                val uri = activity.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                    ContentValues().apply {
                        put(MediaStore.Images.Media.DISPLAY_NAME, file.name)
                        put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                        put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/AkkharaReviewVerified")
                    })!!
                activity.contentResolver.openOutputStream(uri)!!.use { output -> file.inputStream().use { it.copyTo(output) } }
                inst.runOnMainSync {
                    descendants(review).filterIsInstance<TextView>().single { it.text.toString() == doubts.first().alternatives.first() }.performClick()
                    assertNotEquals(text, review.editor.text.toString())
                    assertNull(inserted)
                    descendants(review).single { it.contentDescription == "Undo dictation correction" }.performClick()
                    assertEquals(text, review.editor.text.toString())
                    assertNull(inserted)
                }
            }
            Settings.prefs(context).edit().putBoolean(Settings.EXPERIMENTAL_DICTATION_SUGGESTIONS, false).commit()
            inst.runOnMainSync {
                Engine.call("configure", "settings" to Settings.json(context))
                val doubtsOff = Engine.call("doubtful", "text" to text,
                    "reviewEvidence" to fixture.getJSONArray("evidence")).getJSONArray("doubts")
                assertFalse((0 until doubtsOff.length()).any { doubtsOff.getJSONObject(it).optString("source") == "experimental" })
            }
        } finally {
            Settings.prefs(context).edit().putBoolean(Settings.EXPERIMENTAL_DICTATION_SUGGESTIONS, previous).commit()
            inst.runOnMainSync { Engine.call("configure", "settings" to Settings.json(context)); activity.finish() }
        }
    }
}
