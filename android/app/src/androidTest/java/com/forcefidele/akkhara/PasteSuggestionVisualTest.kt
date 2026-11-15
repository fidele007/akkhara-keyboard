package com.forcefidele.akkhara

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.os.SystemClock
import android.provider.MediaStore
import android.text.InputType
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.accessibilityservice.AccessibilityServiceInfo
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.view.inputmethod.InputContentInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Actual IME, editor, clipboard and touch input on an emulator; no mocked bar state. */
@RunWith(AndroidJUnit4::class)
class PasteSuggestionVisualTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val automation get() = instrumentation.uiAutomation
    private lateinit var activity: Activity
    private lateinit var editor: EditText
    private lateinit var heading: TextView
    private lateinit var imageView: ImageView
    private var acceptedImage = false
    private val copied = "Hello from Akkhara"

    private fun await(message: String, condition: () -> Boolean) {
        val deadline = SystemClock.uptimeMillis() + 20_000
        while (SystemClock.uptimeMillis() < deadline) {
            if (condition()) return
            SystemClock.sleep(100)
        }
        capture("failure")
        fail(message)
    }

    private fun onMain(action: () -> Unit) = instrumentation.runOnMainSync(action)
    private fun text(): String {
        var text = ""
        onMain { text = editor.text.toString() }
        return text
    }

    private fun pasteNode(): AccessibilityNodeInfo? {
        fun find(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
            if (node == null) return null
            if (node.className == SuggestionBar::class.java.name || node.contentDescription in listOf("Paste", "Paste image")) {
                if (node.contentDescription in listOf("Paste", "Paste image")) return node
            }
            for (i in 0 until node.childCount) find(node.getChild(i))?.let { return it }
            return null
        }
        return automation.windows.filter { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
            .firstNotNullOfOrNull { find(it.root) }
    }

    private fun tapPaste() {
        val bounds = Rect()
        pasteNode()!!.getBoundsInScreen(bounds)
        val now = SystemClock.uptimeMillis()
        for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
            val event = MotionEvent.obtain(now, SystemClock.uptimeMillis(), action, bounds.exactCenterX(), bounds.exactCenterY(), 0)
            automation.injectInputEvent(event, true)
            event.recycle()
        }
    }

    private fun capture(name: String) {
        instrumentation.waitForIdleSync()
        SystemClock.sleep(550)
        val file = File(activity.getExternalFilesDir(InstrumentationRegistry.getArguments().getString("captureDir", "paste-visual-tests")), "$name.png")
        file.parentFile!!.mkdirs()
        val screenshot = (1..3).firstNotNullOfOrNull {
            automation.takeScreenshot().also { bitmap -> if (bitmap == null) SystemClock.sleep(250) }
        } ?: error("Screenshot unavailable")
        file.outputStream().use { screenshot.compress(Bitmap.CompressFormat.PNG, 100, it) }
        // Also capture the actual suggestion row for a readable, unscaled visual comparison.
        pasteNode()?.let { node ->
            val bounds = Rect()
            node.getBoundsInScreen(bounds)
            val row = Bitmap.createBitmap(screenshot, 0, bounds.top, screenshot.width, bounds.height())
            File(file.parentFile, "$name-chip.png").outputStream().use { row.compress(Bitmap.CompressFormat.PNG, 100, it) }
            row.recycle()
        }
        screenshot.recycle()
    }

    private fun state(title: String, value: String, inputType: Int = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE) {
        onMain {
            heading.text = title
            editor.inputType = inputType
            editor.setText(value)
            editor.setSelection(editor.length())
            editor.requestFocus()
            val manager = activity.getSystemService(InputMethodManager::class.java)
            manager.restartInput(editor)
            manager.showSoftInput(editor, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    @Test fun pastePromptInTheRealKeyboard() {
        val prefs = Settings.prefs(instrumentation.targetContext)
        val keys = listOf(Settings.APP_LANGUAGE, Settings.LANGUAGE, Settings.CLIPBOARD, Settings.DICTATION)
        val previous = prefs.all.filterKeys { it in keys }
        prefs.edit().putString(Settings.APP_LANGUAGE, "en").putString(Settings.LANGUAGE, "english")
            .putBoolean(Settings.CLIPBOARD, false).putBoolean(Settings.DICTATION, false).commit()
        automation.serviceInfo = automation.serviceInfo.apply {
            flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
        }
        activity = instrumentation.startActivitySync(Intent(instrumentation.targetContext, SettingsActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        val clipboard = activity.getSystemService(ClipboardManager::class.java)
        try {
            onMain {
                activity.window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                val density = activity.resources.displayMetrics.density
                val root = LinearLayout(activity).apply {
                    orientation = LinearLayout.VERTICAL
                    setPadding((24 * density).toInt(), (64 * density).toInt(), (24 * density).toInt(), 0)
                    setBackgroundColor(Color.rgb(247, 248, 250))
                }
                root.addView(TextView(activity).apply { text = "Akkhara · Android clipboard test"; textSize = 16f; setTextColor(Color.DKGRAY) })
                heading = TextView(activity).apply { textSize = 24f; setTextColor(Color.BLACK); setPadding(0, 30, 0, 24) }
                root.addView(heading)
                root.addView(TextView(activity).apply { text = "Clipboard history is OFF"; textSize = 15f; setTextColor(Color.DKGRAY) })
                imageView = ImageView(activity).apply { adjustViewBounds = true; visibility = View.GONE }
                editor = object : EditText(activity) {
                    override fun onCreateInputConnection(info: EditorInfo): InputConnection? {
                        val base = super.onCreateInputConnection(info) ?: return null
                        info.contentMimeTypes = arrayOf("image/png")
                        return object : InputConnectionWrapper(base, false) {
                            override fun commitContent(content: InputContentInfo, flags: Int, opts: android.os.Bundle?): Boolean {
                                if (flags and InputConnection.INPUT_CONTENT_GRANT_READ_URI_PERMISSION != 0) content.requestPermission()
                                val bitmap = activity.contentResolver.openInputStream(content.contentUri)?.use(android.graphics.BitmapFactory::decodeStream)
                                acceptedImage = bitmap != null
                                imageView.post { imageView.setImageBitmap(bitmap); imageView.visibility = View.VISIBLE }
                                content.releasePermission()
                                return acceptedImage
                            }
                        }
                    }
                }.apply { textSize = 22f; minLines = 3; setTextColor(Color.BLACK); setBackgroundColor(Color.WHITE) }
                root.addView(editor, LinearLayout.LayoutParams(-1, -2).apply { topMargin = 24 })
                root.addView(imageView, LinearLayout.LayoutParams((120 * density).toInt(), (120 * density).toInt()).apply { topMargin = 20 })
                activity.setContentView(root)
                clipboard.setPrimaryClip(ClipData.newPlainText("Test copy", copied))
            }

            state("1 · Paste offered in an empty field", "")
            await("Empty editor must offer Paste") { pasteNode()?.contentDescription == "Paste" }
            await("Text chip must preview the copied text") { pasteNode()?.text?.toString() == copied }
            capture("01-empty-field")

            onMain { heading.text = "2 · Suggestions replace Paste while typing" }
            instrumentation.sendStringSync("hel")
            await("Suggestions must replace Paste while typing") { text() == "hel" && pasteNode() == null }
            SystemClock.sleep(1200)
            capture("02-word-suggestions")

            onMain { heading.text = "3 · Paste returns on a new line" }
            instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_ENTER)
            await("Newline must reoffer the same clipboard") { text().endsWith("\n") && pasteNode() != null }
            capture("03-newline")
            tapPaste()
            await("Tapping Paste must insert clipboard text") { text().contains(copied) }
            onMain { heading.text = "4 · Clipboard text inserted" }
            capture("04-text-pasted")

            instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_ENTER)
            await("Paste must return after pasting and entering a newline") { text().endsWith("\n") && pasteNode() != null }
            tapPaste()
            await("The same clipboard must paste twice") { text().split(copied).size == 3 }
            onMain { heading.text = "5 · Same copy pasted twice" }
            capture("05-repeated-paste")

            // A copy already pasted is not offered mid-line again; a fresh one takes the free slot.
            onMain { clipboard.setPrimaryClip(ClipData.newPlainText("Test copy", "$copied, again")) }
            state("6 · A fresh copy beside the suggestions", "42", InputType.TYPE_CLASS_NUMBER)
            await("A fresh copy must take a free slot mid-line") { text() == "42" && pasteNode() != null }
            capture("06-no-suggestions")

            state("7 · Copied links paste unchanged", "")
            onMain { clipboard.setPrimaryClip(ClipData.newPlainText("Link", "https://example.com/akkhara?q=khmer&source=clipboard-preview&language=en")) }
            await("Link must offer a preview") { pasteNode()?.text?.toString() == "https://example.com/akkhara?q=khmer&source=clipboard-preview&language=en" }
            capture("07-link-offer")
            tapPaste()
            await("Link must paste intact") { text() == "https://example.com/akkhara?q=khmer&source=clipboard-preview&language=en" }
            capture("07-link-pasted")

            val uri = activity.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                ContentValues().apply { put(MediaStore.Images.Media.DISPLAY_NAME, "akkhara-clipboard-test.png"); put(MediaStore.Images.Media.MIME_TYPE, "image/png") })!!
            try {
                val bitmap = Bitmap.createBitmap(240, 240, Bitmap.Config.ARGB_8888)
                Canvas(bitmap).apply {
                    drawColor(Color.rgb(216, 239, 230))
                    drawCircle(120f, 120f, 75f, Paint().apply { color = Color.rgb(35, 109, 85) })
                    drawRect(95f, 55f, 145f, 185f, Paint().apply { color = Color.WHITE })
                    drawRect(55f, 95f, 185f, 145f, Paint().apply { color = Color.WHITE })
                }
                activity.contentResolver.openOutputStream(uri)!!.use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                bitmap.recycle()
                state("8 · Image paste offered", "")
                onMain { clipboard.setPrimaryClip(ClipData.newUri(activity.contentResolver, "Image", uri)) }
                await("Compatible editor must offer Paste image") { pasteNode()?.contentDescription == "Paste image" }
                capture("08-image-offer")
                tapPaste()
                await("Image must reach the editor") { acceptedImage }
                onMain { heading.text = "9 · Image received by the editor" }
                capture("09-image-pasted")
            } finally { activity.contentResolver.delete(uri, null, null) }
            assertFalse(Settings.flag(activity, Settings.CLIPBOARD))
        } finally {
            onMain { clipboard.clearPrimaryClip() }
            val restore = prefs.edit()
            keys.forEach { key ->
                when (val value = previous[key]) {
                    is Boolean -> restore.putBoolean(key, value)
                    is String -> restore.putString(key, value)
                    else -> restore.remove(key)
                }
            }
            restore.commit()
            activity.finish()
        }
    }
}
