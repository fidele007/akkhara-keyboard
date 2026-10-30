package com.forcefidele.akkhara

import android.app.Application
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 36], application = Application::class)
class DictationReviewTest {
    private fun descendants(view: View): List<View> = listOf(view) +
        if (view is ViewGroup) (0 until view.childCount).flatMap { descendants(view.getChildAt(it)) } else emptyList()

    @Test fun selectedKhmerWordCanBeReplacedBeforeExplicitInsertion() {
        L10n.khmer = false
        var inserted: String? = null
        val review = DictationReview(RuntimeEnvironment.getApplication(), "ថ្ងៃនែះ", {}, { inserted = it }, {})
        review.editor.setSelection(4, 7)
        review.connection.commitText("នេះ", 1)
        assertEquals("ថ្ងៃនេះ", review.editor.text.toString())
        assertNull(inserted)
        descendants(review).filterIsInstance<TextView>().single { it.text.toString() == "Insert" }.performClick()
        assertEquals("ថ្ងៃនេះ", inserted)
    }

    @Test fun cancelDoesNotInsertTheDraft() {
        L10n.khmer = false
        var cancelled = false
        var inserted = false
        val review = DictationReview(RuntimeEnvironment.getApplication(), "សួស្តី", { cancelled = true }, { inserted = true }, {})
        review.connection.commitText("!", 1)
        descendants(review).single { it.contentDescription == "Cancel" }.performClick()
        assertTrue(cancelled)
        assertFalse(inserted)
    }

    @Test fun keyboardEditsAndEnterStayInTheDraft() {
        val service = Robolectric.buildService(AkkharaIME::class.java).create().get()
        // No native engine in a JVM test; keep the grid on its existing Latin page.
        Settings.prefs(service).edit().putString(Settings.LANGUAGE, "english").apply()
        service.onCreateInputView()
        val review = DictationReview(service, "ថ្ងៃនែះ", {}, {}, {})
        AkkharaIME::class.java.getDeclaredField("dictationReview").apply { isAccessible = true }.set(service, review)
        review.editor.setSelection(4, 7)
        service.onText("នេះ")
        assertEquals("ថ្ងៃនេះ", review.editor.text.toString())
        service.onKey(KeyModel(JSONObject().put("action", "enter").put("label", "Enter").put("width", 1)))
        assertEquals("ថ្ងៃនេះ\n", review.editor.text.toString())
        service.onKey(KeyModel(JSONObject().put("action", "backspace").put("label", "Delete").put("width", 1)))
        assertEquals("ថ្ងៃនេះ", review.editor.text.toString())
        assertFalse(review.editor.showSoftInputOnFocus)
    }
}
