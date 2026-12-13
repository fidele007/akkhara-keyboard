package com.forcefidele.akkhara

import android.app.Activity
import android.content.Intent
import android.graphics.Rect
import android.os.SystemClock
import android.view.MotionEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.accessibilityservice.AccessibilityServiceInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.LinearLayout
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class DragDeleteEmulatorTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val ui get() = inst.uiAutomation
    private fun await(message: String, check: () -> Boolean) {
        val end = SystemClock.uptimeMillis() + 15_000
        while (SystemClock.uptimeMillis() < end) {
            if (check()) return
            SystemClock.sleep(100)
        }
        fail(message)
    }
    @Test fun deletesGraphemesAndRestoresInRealIme() {
        val prefs = Settings.prefs(inst.targetContext)
        val old = prefs.all
        prefs.edit().putString(Settings.APP_LANGUAGE, "en").putString(Settings.LANGUAGE, "english")
            .putBoolean(Settings.DICTATION, false).putBoolean(Settings.DRAG_DELETE_BY_WORD, false).commit()
        ui.serviceInfo = ui.serviceInfo.apply { flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS }
        val app = inst.startActivitySync(Intent(inst.targetContext, SettingsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        lateinit var editor: EditText
        inst.runOnMainSync {
            editor = EditText(app).apply { minLines = 4; textSize = 24f; setText("abc👨‍👩‍👧‍👦"); setSelection(length()) }
            app.setContentView(LinearLayout(app).apply { orientation = LinearLayout.VERTICAL; setPadding(24, 150, 24, 0); addView(editor) })
            editor.requestFocus()
            editor.postDelayed({
                val manager = app.getSystemService(InputMethodManager::class.java)
                manager.restartInput(editor)
                manager.showSoftInput(editor, InputMethodManager.SHOW_IMPLICIT)
            }, 500)
        }
        fun text(): String { var s = ""; inst.runOnMainSync { s = editor.text.toString() }; return s }
        fun find(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
            if (node == null) return null
            val r = Rect()
            node.getBoundsInScreen(r)
            val d = inst.targetContext.resources.displayMetrics.density
            if (node.childCount == 0 && r.width() > 300*d && r.height() in (180*d).toInt()..(240*d).toInt()) return node
            for (i in 0 until node.childCount) find(node.getChild(i))?.let { return it }
            return null
        }
        var bounds = Rect()
        try {
            await("Keyboard must appear") {
                val node = ui.windows.filter { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }.firstNotNullOfOrNull { find(it.root) }
                node?.getBoundsInScreen(bounds)

                node != null && bounds.height() > 0
            }
            SystemClock.sleep(1200)
            ui.windows.filter { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }.firstNotNullOf { find(it.root) }.getBoundsInScreen(bounds)
            // English has four equal-height rows; backspace ends row three.
            val d = app.resources.displayMetrics.density
            fun rowCenter(row: Int) = bounds.top + 4*d + (bounds.height()-8*d)/4 * (row + .5f)
            fun tap(x: Float, y: Float) {
                val time = SystemClock.uptimeMillis()
                for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                    val event = MotionEvent.obtain(time, SystemClock.uptimeMillis(), action, x, y, 0)
                    ui.injectInputEvent(event, true)
                    event.recycle()
                }
            }
            fun imeText(label: String) = ui.windows
                .filter { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
                .firstNotNullOfOrNull { window ->
                    window.root?.findAccessibilityNodeInfosByText(label)?.firstOrNull { it.text?.toString() == label }
                }
            var down = SystemClock.uptimeMillis()
            fun send(action: Int, chars: Float) {
                val x = bounds.right - bounds.width() * .075f - chars*12*d
                val e = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, x, rowCenter(2), 0)
                ui.injectInputEvent(e, true); e.recycle()
            }
            send(MotionEvent.ACTION_DOWN, 0f)
            send(MotionEvent.ACTION_MOVE, 1.1f)
            await("Family emoji must be removed as one character") { text() == "abc" }
            send(MotionEvent.ACTION_MOVE, 3.1f)
            await("Drag must delete individual letters") { text() == "a" }
            send(MotionEvent.ACTION_MOVE, 1.1f)
            await("Sliding back must restore letters") { text() == "abc" }
            send(MotionEvent.ACTION_MOVE, 0f)
            await("Sliding to origin must restore the emoji") { text() == "abc👨‍👩‍👧‍👦" }
            send(MotionEvent.ACTION_UP, 0f)
            assertEquals("abc👨‍👩‍👧‍👦", text())
            inst.runOnMainSync { editor.setText("abកុំ"); editor.setSelection(editor.length()) }
            down = SystemClock.uptimeMillis()
            send(MotionEvent.ACTION_DOWN, 0f); send(MotionEvent.ACTION_MOVE, 1.1f); send(MotionEvent.ACTION_UP, 1.1f)
            await("Khmer combining sequence must stay intact") { text() == "ab" }
            val file = File(app.getExternalFilesDir("parity"), "character-drag-delete-android.png")
            file.parentFile!!.mkdirs()
            ui.takeScreenshot()!!.let { bitmap -> file.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle() }

            tap(bounds.left + bounds.width() * .28f, rowCenter(3))
            await("Emoji panel must appear") { imeText("Search emoji") != null }
            val search = Rect()
            imeText("Search emoji")!!.getBoundsInScreen(search)
            tap(search.exactCenterX(), search.exactCenterY())
            await("Keyboard must reappear under search") {
                ui.windows.filter { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
                    .firstNotNullOfOrNull { find(it.root) }?.let { it.getBoundsInScreen(bounds); true } ?: false
            }
            for (position in listOf(.05f, .15f, .25f)) {
                tap(bounds.left + bounds.width() * position, rowCenter(0))
            }
            await("Letters must go to the search query") { imeText("qwe") != null }
            down = SystemClock.uptimeMillis()
            send(MotionEvent.ACTION_DOWN, 0f)
            send(MotionEvent.ACTION_MOVE, 2.1f)
            await("Search drag must delete two characters") { imeText("q") != null }
            send(MotionEvent.ACTION_MOVE, 1.1f)
            await("Reversing the search drag must restore a character") { imeText("qw") != null }
            send(MotionEvent.ACTION_UP, 1.1f)
            assertEquals("ab", text())
        } finally {
            inst.runOnMainSync { app.finish() }
            prefs.edit().clear().apply {
                old.forEach { (key, value) -> when (value) { is Boolean -> putBoolean(key, value); is String -> putString(key, value); is Int -> putInt(key, value) } }
            }.commit()
        }
    }
}
