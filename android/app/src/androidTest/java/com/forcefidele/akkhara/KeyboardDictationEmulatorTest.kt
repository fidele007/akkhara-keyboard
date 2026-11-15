package com.forcefidele.akkhara

import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Intent
import android.os.SystemClock
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.LinearLayout
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** The keyboard's own mic panel: listen, finish, review, insert into a host field. */
@RunWith(AndroidJUnit4::class)
class KeyboardDictationEmulatorTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val ui get() = inst.uiAutomation

    private fun keyboardNodes(): List<AccessibilityNodeInfo> {
        val out = ArrayList<AccessibilityNodeInfo>()
        fun walk(n: AccessibilityNodeInfo?) { if (n == null) return; out += n; for (i in 0 until n.childCount) walk(n.getChild(i)) }
        ui.windows.filter { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }.forEach { walk(it.root) }
        return out
    }

    private fun await(message: String, seconds: Int = 90, find: () -> AccessibilityNodeInfo?): AccessibilityNodeInfo {
        val end = SystemClock.uptimeMillis() + seconds * 1000L
        while (SystemClock.uptimeMillis() < end) { find()?.let { return it }; SystemClock.sleep(200) }
        val seen = keyboardNodes().mapNotNull { it.text ?: it.contentDescription }
        fail("$message; keyboard shows $seen"); throw IllegalStateException()
    }

    private fun click(label: String) {
        var node = await("Missing $label") { keyboardNodes().firstOrNull { it.contentDescription?.toString() == label || it.text?.toString() == label } }
        while (!node.isClickable && node.parent != null) node = node.parent
        assertTrue("click $label", node.performAction(AccessibilityNodeInfo.ACTION_CLICK))
    }

    @Test fun dictatesThroughTheKeyboardAndInsertsTheReviewedText() {
        val context = inst.targetContext
        val prefs = Settings.prefs(context)
        val old = prefs.all
        prefs.edit().putString(Settings.APP_LANGUAGE, "en").putString(Settings.LANGUAGE, "khmer")
            .putBoolean(Settings.DICTATION, true).putBoolean(Settings.DICTATION_TYPO_CORRECTION, true).commit()
        val input = File(context.filesDir, "dictation-test.wav")
        val previous = input.takeIf { it.exists() }?.readBytes()
        val fixture = File(context.getExternalFilesDir("parity"), "speech.wav")
        assertTrue("Push the canonical 16kHz test WAV to parity/speech.wav", fixture.exists())
        input.writeBytes(fixture.readBytes())
        ui.serviceInfo = ui.serviceInfo.apply { flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS }
        val app = inst.startActivitySync(Intent(context, SettingsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        lateinit var editor: EditText
        inst.runOnMainSync {
            editor = EditText(app).apply { minLines = 3; textSize = 24f }
            app.setContentView(LinearLayout(app).apply { orientation = LinearLayout.VERTICAL; setPadding(24, 150, 24, 0); addView(editor) })
            app.window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            editor.requestFocus()
            editor.postDelayed({
                val manager = app.getSystemService(InputMethodManager::class.java)
                manager.restartInput(editor)
                manager.showSoftInput(editor, InputMethodManager.SHOW_IMPLICIT)
            }, 500)
        }
        fun typed(): String { var s = ""; inst.runOnMainSync { s = editor.text.toString() }; return s }
        try {
            click("Dictation")                         // the mic on the suggestion bar
            click("Done")                              // finish listening
            val review = await("The review must show the transcript") {
                keyboardNodes().firstOrNull { it.isEditable && it.text?.toString().orEmpty().contains("ខ្ញុំចង់សួរបង") }
            }
            println("REVIEW ${review.text}")
            SystemClock.sleep(500)
            File(app.getExternalFilesDir("parity"), "keyboard-dictation-review.png").let { file ->
                ui.takeScreenshot()!!.let { bitmap -> file.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle() }
            }
            // Tap the underlined word (the model's រឹង for រឿង): its alternatives appear as chips.
            val before = keyboardNodes().mapNotNull { it.text?.toString() }.toSet()
            val bounds = android.graphics.Rect().also { review.getBoundsInScreen(it) }
            val x = bounds.left + bounds.width() * 0.707f
            val y = bounds.centerY().toFloat()
            val down = SystemClock.uptimeMillis()
            for (action in listOf(android.view.MotionEvent.ACTION_DOWN, android.view.MotionEvent.ACTION_UP)) {
                android.view.MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, x, y, 0)
                    .also { ui.injectInputEvent(it, true); it.recycle() }
            }
            val chips = await("Tapping a doubted word must offer alternatives", 10) {
                keyboardNodes().mapNotNull { it.text?.toString() }.filter { it !in before }.takeIf { it.isNotEmpty() }?.let { keyboardNodes().first { n -> n.text?.toString() == it[0] } }
            }
            println("CHIPS ${keyboardNodes().mapNotNull { it.text?.toString() }.filter { it !in before }}")
            File(app.getExternalFilesDir("parity"), "keyboard-dictation-alternatives.png").let { file ->
                ui.takeScreenshot()!!.let { bitmap -> file.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle() }
            }
            assertNotNull(chips)
            click("Insert")
            val end = SystemClock.uptimeMillis() + 10_000
            while (!typed().contains("ខ្ញុំចង់សួរបង") && SystemClock.uptimeMillis() < end) SystemClock.sleep(200)
            assertTrue("inserted into the host field: ${typed()}", typed().contains("ខ្ញុំចង់សួរបង") && typed().endsWith("មួយ"))
            val trace = Diagnostics.lines(context, Diagnostics.DICTATION).joinToString("\n")
            assertTrue("dictation trace tells the story: $trace", listOf("listening", "decoded", "finished", "result:", "review:", "inserted").all { it in trace })
            assertFalse("the trace never holds what was said", "ខ្ញុំ" in trace)
        } finally {
            inst.runOnMainSync { app.finish() }
            if (previous != null) input.writeBytes(previous) else input.delete()
            fixture.delete()
            prefs.edit().clear().apply {
                old.forEach { (key, value) -> when (value) { is Boolean -> putBoolean(key, value); is String -> putString(key, value); is Int -> putInt(key, value) } }
            }.commit()
        }
    }

    /** Dictate, fix the model's រឹង to រឿង in the review, insert: that phrase is queued for donation (stand-in transport). */
    @Test fun aPhraseFixedInTheReviewIsDonated() {
        val context = inst.targetContext
        val prefs = Settings.prefs(context)
        val old = prefs.all
        prefs.edit().putString(Settings.APP_LANGUAGE, "en").putString(Settings.LANGUAGE, "khmer")
            .putBoolean(Settings.DICTATION, true).putBoolean(Settings.DICTATION_TYPO_CORRECTION, true).putBoolean(Settings.DONATE_DICTATIONS, true).commit()
        DictationDonation.keyOverride = "test-key"
        val sent = java.util.Collections.synchronizedList(mutableListOf<org.json.JSONObject>())
        DictationDonation.transport = { _, _, meta, _ -> sent += org.json.JSONObject(java.net.URLDecoder.decode(meta, "UTF-8")); 200 }
        val input = File(context.filesDir, "dictation-test.wav")
        val previous = input.takeIf { it.exists() }?.readBytes()
        val fixture = File(context.getExternalFilesDir("parity"), "speech.wav")
        assertTrue("Push the canonical 16kHz test WAV to parity/speech.wav", fixture.exists())
        input.writeBytes(fixture.readBytes())
        ui.serviceInfo = ui.serviceInfo.apply { flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS }
        val app = inst.startActivitySync(Intent(context, SettingsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        lateinit var editor: EditText
        inst.runOnMainSync {
            editor = EditText(app).apply { minLines = 3; textSize = 24f }
            app.setContentView(LinearLayout(app).apply { orientation = LinearLayout.VERTICAL; setPadding(24, 150, 24, 0); addView(editor) })
            app.window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            editor.requestFocus()
            editor.postDelayed({
                val manager = app.getSystemService(InputMethodManager::class.java)
                manager.restartInput(editor)
                manager.showSoftInput(editor, InputMethodManager.SHOW_IMPLICIT)
            }, 500)
        }
        try {
            click("Dictation")
            click("Done")
            val review = await("The review must show the transcript") {
                keyboardNodes().firstOrNull { it.isEditable && it.text?.toString().orEmpty().contains("ខ្ញុំចង់សួរបង") }
            }
            val heard = review.text.toString()
            val fixed = heard.replace("រឹង", "រឿង")
            assertNotEquals("the model's រឹង is there to fix", heard, fixed)
            assertTrue(review.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, android.os.Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, fixed) }))
            click("Insert")
            val end = SystemClock.uptimeMillis() + 15_000
            while (sent.isEmpty() && SystemClock.uptimeMillis() < end) SystemClock.sleep(200)
            assertEquals("one corrected phrase donated", 1, sent.size)
            assertEquals(fixed, sent[0].getString("text"))
            assertTrue("a clip of the dictation: ${sent[0]}", sent[0].getDouble("dur") > 3.0)
        } finally {
            inst.runOnMainSync { app.finish() }
            DictationDonation.keyOverride = null
            if (previous != null) input.writeBytes(previous) else input.delete()
            fixture.delete()
            prefs.edit().clear().apply {
                old.forEach { (key, value) -> when (value) { is Boolean -> putBoolean(key, value); is String -> putString(key, value); is Int -> putInt(key, value) } }
            }.commit()
            File(context.noBackupFilesDir, "donations").listFiles()?.forEach { it.delete() }
        }
    }
}
