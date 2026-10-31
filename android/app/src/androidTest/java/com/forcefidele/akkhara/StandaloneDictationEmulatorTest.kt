package com.forcefidele.akkhara

import android.content.ClipboardManager
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.After
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class StandaloneDictationEmulatorTest {
    @After fun removeFixture() { File(InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir("parity"), "speech.wav").delete() }

    @Test fun recordsEditsAndCopiesActualModelTranscript() = run(pause = false)

    /** The clip, 1.5 s of silence, the clip: the pause commits phrase one and both come out in order. */
    @Test fun commitsPhrasesAtAPause() = run(pause = true)

    private fun run(pause: Boolean) {
        val inst = InstrumentationRegistry.getInstrumentation()
        val context = inst.targetContext
        val prefs = Settings.prefs(context)
        prefs.edit().putString(Settings.APP_LANGUAGE, "en").putBoolean("onboardingSeen", true).commit()
        val input = File(context.filesDir, "dictation-test.wav")
        val previous = input.takeIf { it.exists() }?.readBytes()
        val fixture = File(context.getExternalFilesDir("parity"), "speech.wav")
        assertTrue("Push the canonical 16kHz test WAV to parity/speech.wav", fixture.exists())
        val clip = fixture.readBytes()
        input.writeBytes(if (pause) clip + ByteArray(48_000) + clip.copyOfRange(44, clip.size) else clip)
        val activity = inst.startActivitySync(Intent(context, SettingsActivity::class.java)
            .putExtra(SettingsActivity.SCREEN, "DICTATION").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        inst.runOnMainSync { activity.window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
        fun find(node: AccessibilityNodeInfo?, match: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo? {
            if (node == null) return null
            if (match(node)) return node
            for (i in 0 until node.childCount) find(node.getChild(i), match)?.let { return it }
            return null
        }
        fun await(message: String, match: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo {
            val end = SystemClock.uptimeMillis() + 90_000
            while (SystemClock.uptimeMillis() < end) {
                find(inst.uiAutomation.rootInActiveWindow, match)?.let { return it }
                SystemClock.sleep(150)
            }
            val seen = mutableListOf<String>()
            fun dump(n: AccessibilityNodeInfo?) { if (n == null) return; n.text?.let { seen += it.toString() }; for (i in 0 until n.childCount) dump(n.getChild(i)) }
            dump(inst.uiAutomation.rootInActiveWindow)
            error("$message; screen text: $seen")
        }
        fun click(text: String) {
            var node = await("Missing $text") { it.text?.toString() == text }
            while (!node.isClickable && node.parent != null) node = node.parent
            assertTrue(node.performAction(AccessibilityNodeInfo.ACTION_CLICK))
        }
        try {
            click("Start recording")
            click("Finish dictation")
            // Complete clip: opening, middle and closing words must all be present (the model renders រឿង as រឹង).
            val transcript = await("The real ONNX model must transcribe the complete recording") {
                val t = it.text?.toString().orEmpty()
                it.isEditable && t.contains("ខ្ញុំចង់សួរបង") && t.endsWith("មួយ។") &&
                    // a committed phrase is decoded on its own, so its first word may differ from the single-clip decode
                    (if (pause) Regex("ខ្ញុំចង់សួរបង").findAll(t).count() == 2 else t.startsWith("តើបងនៅទំនេរទេ"))
            }
            val edited = "${transcript.text} កែហើយ"
            assertTrue(transcript.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT,
                Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, edited) }))
            click("Copy text")
            await("Copy acknowledgement must appear") { it.text?.toString() == "Copied" }
            inst.runOnMainSync { assertEquals(edited, context.getSystemService(ClipboardManager::class.java).primaryClip!!.getItemAt(0).text.toString()) }
            val file = File(activity.getExternalFilesDir("parity"), "standalone-dictation.png")
            inst.uiAutomation.takeScreenshot()!!.let { bitmap -> file.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle() }
        } finally {
            inst.runOnMainSync { activity.finish() }
            if (previous != null) input.writeBytes(previous) else input.delete()
        }
    }
}
