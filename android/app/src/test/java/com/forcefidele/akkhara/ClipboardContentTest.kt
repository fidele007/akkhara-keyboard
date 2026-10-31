package com.forcefidele.akkhara

import android.app.Application
import android.content.ClipData
import android.content.ClipDescription
import android.net.Uri
import android.os.PersistableBundle
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputContentInfo
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 36], application = Application::class)
class ClipboardContentTest {
    private val context get() = RuntimeEnvironment.getApplication()

    @Test fun readsEveryTextAndLinkItemWithoutChangingWhitespace() {
        val clip = ClipData.newPlainText("Text", " សួស្តី\n")
        clip.addItem(ClipData.Item(Uri.parse("https://example.com/path?q=khmer")))
        assertEquals(listOf(ClipboardContent.Text(" សួស្តី\n"), ClipboardContent.Text("https://example.com/path?q=khmer")),
            ClipboardContent.read(context, clip))
    }

    @Test fun imagesAreContentAndNeverUriText() {
        val uri = Uri.parse("content://images/copied.png")
        val clip = ClipData(ClipDescription("Image", arrayOf("image/png")), ClipData.Item(uri))
        assertEquals(listOf(ClipboardContent.Image(uri, "image/png")), ClipboardContent.read(context, clip))
        clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
        assertTrue(ClipboardContent.read(context, clip).isEmpty())
        assertTrue(ClipboardContent.read(context, null).isEmpty())
    }

    @Test fun imagePasteChecksSupportFinishesCompositionAndGrantsReadAccess() {
        val image = ClipboardContent.Image(Uri.parse("content://images/copied.png"), "image/png")
        var committed = false
        var finished = false
        val connection = object : BaseInputConnection(View(context), true) {
            override fun finishComposingText(): Boolean { finished = true; return true }
            override fun commitContent(info: InputContentInfo, flags: Int, opts: android.os.Bundle?): Boolean {
                assertTrue(finished)
                assertEquals(image.uri, info.contentUri)
                assertTrue(info.description.hasMimeType("image/png"))
                assertEquals(InputConnection.INPUT_CONTENT_GRANT_READ_URI_PERMISSION, flags)
                committed = true
                return true
            }
        }
        val editor = EditorInfo()
        assertFalse(ClipboardContent.pasteImage(image, connection, editor))
        assertFalse(committed)
        editor.contentMimeTypes = arrayOf("image/*")
        assertTrue(ClipboardContent.pasteImage(image, connection, editor))
        assertTrue(committed)
    }

    @Test fun rejectedImagesAndRevokedPermissionsDoNotCrash() {
        val image = ClipboardContent.Image(Uri.parse("content://images/copied.png"), "image/png")
        val editor = EditorInfo().apply { contentMimeTypes = arrayOf("image/png") }
        val connection = object : BaseInputConnection(View(context), true) {
            override fun commitContent(info: InputContentInfo, flags: Int, opts: android.os.Bundle?): Boolean {
                throw SecurityException("Expired clipboard grant")
            }
        }
        assertFalse(ClipboardContent.pasteImage(image, connection, editor))
    }

    @Test fun clipboardButtonAndCurrentItemsWorkWithHistoryOff() {
        L10n.khmer = false
        Settings.prefs(context).edit().putBoolean(Settings.CLIPBOARD, false).apply()
        var opened = false
        val strip = QuickStrip(context, {}, {}, { opened = true }, {}, {})
        (0 until strip.childCount).map(strip::getChildAt).single { it.contentDescription == "Clipboard" }.performClick()
        assertTrue(opened)
        val item = ClipboardContent.Text("Copied without history")
        var pasted: ClipboardContent? = null
        val panel = ClipboardPanel(context, emptyList(), {}, { _, _ -> }, {}, {}, listOf(item)) { pasted = it }
        fun descendants(view: View): List<View> = listOf(view) + if (view is ViewGroup)
            (0 until view.childCount).flatMap { descendants(view.getChildAt(it)) } else emptyList()
        descendants(panel).filterIsInstance<android.widget.TextView>().single { it.text.toString() == item.value }.performClick()
        assertEquals(item, pasted)
        assertEquals("[]", Settings.prefs(context).getString(Settings.CLIPBOARD_ITEMS, "[]"))
    }
}
