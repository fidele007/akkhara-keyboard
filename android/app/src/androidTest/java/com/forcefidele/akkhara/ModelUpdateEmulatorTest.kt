package com.forcefidele.akkhara

import android.content.Intent
import android.os.SystemClock
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class ModelUpdateEmulatorTest {
    @Test fun discoversAndInstallsNewModel() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val context = inst.targetContext
        val prefs = Settings.prefs(context)
        prefs.edit().putString(Settings.APP_LANGUAGE, "en").putBoolean("onboardingSeen", true).commit()
        val root = File(context.noBackupFilesDir, "dictation")
        val existing = Dictation.installed(context)
        val old = existing ?: File(root, "parity-old").apply {
            mkdirs()
            File(this, "model.onnx").writeBytes(byteArrayOf())
            File(this, "vocab.json").writeText("{}")
        }
        val metadata = File(old, "model-info.json")
        val previousMetadata = metadata.takeIf { it.exists() }?.readBytes()
        metadata.writeText(Dictation.Latest("parity-old.zip.bin", 0, 1, "").json().toString())
        var installed = false
        val activity = inst.startActivitySync(Intent(context, SettingsActivity::class.java)
            .putExtra(SettingsActivity.SCREEN, "DICTATION").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        inst.runOnMainSync { activity.window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
        fun await(message: String, seconds: Int = 30, check: () -> Boolean) {
            val end = SystemClock.uptimeMillis() + seconds * 1000
            while (SystemClock.uptimeMillis() < end) { if (check()) return; SystemClock.sleep(150) }
            fail("$message; error=${Dictation.error}")
        }
        fun find(node: AccessibilityNodeInfo?, text: String): AccessibilityNodeInfo? {
            if (node == null) return null
            if (node.text?.toString() == text) return node
            for (i in 0 until node.childCount) find(node.getChild(i), text)?.let { return it }
            return null
        }
        try {
            await("Update action must be offered") { find(inst.uiAutomation.rootInActiveWindow, "Update model") != null }
            val node = find(inst.uiAutomation.rootInActiveWindow, "Update model")!!
            var button = node
            while (!button.isClickable && button.parent != null) button = button.parent
            assertTrue(button.performAction(AccessibilityNodeInfo.ACTION_CLICK))
            await("Downloaded model must finish installing", 600) { Dictation.progress == null && Dictation.installedInfo(context)?.version == 1 }
            installed = true
            assertNull(Dictation.error)
            assertFalse(Dictation.updateAvailable(context))
            assertTrue(File(Dictation.installed(context)!!, "model.onnx").length() > 300_000_000)
            val file = File(activity.getExternalFilesDir("parity"), "voice-model-updated.png")
            file.parentFile!!.mkdirs()
            SystemClock.sleep(700)
            inst.uiAutomation.takeScreenshot()!!.let { bitmap -> file.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle() }
        } finally {
            if (!installed) {
                if (existing == null) old.deleteRecursively()
                else if (previousMetadata != null) metadata.writeBytes(previousMetadata) else metadata.delete()
            }
            inst.runOnMainSync { activity.finish() }
        }
    }
}
