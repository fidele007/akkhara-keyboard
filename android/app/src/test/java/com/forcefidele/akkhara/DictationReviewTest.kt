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
    @Test fun acceptedSuggestionsCanBeUndoneWithoutInsertingOrLosingHighlights() {
        L10n.khmer = false
        var inserted: String? = null
        val review = DictationReview(RuntimeEnvironment.getApplication(), "កខ គឃ", {}, { inserted = it }, {},
            doubts = listOf(Doubt(0, 2, listOf("ង")), Doubt(3, 5, listOf("ចឆ"))))
        val undo = descendants(review).single { it.contentDescription == "Undo dictation correction" }
        assertFalse(undo.isEnabled)
        review.tapAt(0)
        descendants(review).filterIsInstance<TextView>().single { it.text.toString() == "ង" }.performClick()
        assertEquals("ង គឃ", review.editor.text.toString())
        assertTrue(undo.isEnabled)
        assertNull(inserted)
        review.tapAt(2)
        descendants(review).filterIsInstance<TextView>().single { it.text.toString() == "ចឆ" }.performClick()
        assertEquals("ង ចឆ", review.editor.text.toString())
        undo.performClick()
        assertEquals("ង គឃ", review.editor.text.toString())
        undo.performClick()
        assertEquals("កខ គឃ", review.editor.text.toString())
        assertFalse(undo.isEnabled)
        val spans = review.editor.text.getSpans(0, review.editor.length(), android.text.style.UnderlineSpan::class.java)
        assertEquals(2, spans.size)
        assertNull(inserted)
        descendants(review).filterIsInstance<TextView>().single { it.text.toString() == "Insert" }.performClick()
        assertEquals("កខ គឃ", inserted)
    }

    @Test fun experimentalReviewIsOffByDefaultAndPhraseEvidenceOffsetsMove() {
        val context = RuntimeEnvironment.getApplication()
        Settings.prefs(context).edit().remove(Settings.EXPERIMENTAL_DICTATION_SUGGESTIONS).commit()
        assertFalse(Settings.flag(context, Settings.EXPERIMENTAL_DICTATION_SUGGESTIONS))
        assertFalse(Settings.json(context).getBoolean("experimentalDictationSuggestions"))
        val evidence = JSONObject().put("start", 0).put("text", "ក")
        val joined = Transcript("😀") + Transcript("ក", reviewEvidence = listOf(evidence))
        assertEquals(3, joined.reviewEvidence.single().getInt("start"))
        assertEquals(0, evidence.getInt("start"))
        assertEquals("😀 ក", joined.text)
    }

    private fun descendants(view: View): List<View> = listOf(view) +
        if (view is ViewGroup) (0 until view.childCount).flatMap { descendants(view.getChildAt(it)) } else emptyList()

    @Test fun reviewKeepsKeyboardHeightAndReturnsFromCorrections() {
        L10n.khmer = false
        val service = Robolectric.buildService(AkkharaIME::class.java).create().get()
        Settings.prefs(service).edit().putString(Settings.LANGUAGE, "english")
            .putString(Settings.APP_LANGUAGE, "en").apply()
        val root = service.onCreateInputView() as ViewGroup
        val content = root.getChildAt(0) as ViewGroup
        val bar = content.getChildAt(0)
        val keys = content.getChildAt(content.childCount - 1)
        ((keys as ViewGroup).getChildAt(0) as KeyboardView).setGrid(List(4) {
            listOf(KeyModel(JSONObject().put("label", "a").put("text", "a").put("action", "character").put("width", 100)))
        })
        val density = service.resources.displayMetrics.density
        fun measure() {
            root.measure(View.MeasureSpec.makeMeasureSpec((360 * density).toInt(), View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
            root.layout(0, 0, root.measuredWidth, root.measuredHeight)
        }
        measure()
        val normalHeight = root.height
        val show = AkkharaIME::class.java.getDeclaredMethod("showDictationReview", Transcript::class.java)
            .apply { isAccessible = true }
        show.invoke(service, Transcript("សួស្តី"))
        val review = root.getChildAt(1) as DictationReview
        measure()
        assertEquals(normalHeight, root.height)
        assertEquals(normalHeight, review.height)
        assertEquals(View.INVISIBLE, content.visibility)
        assertFalse(review.editor.isFocusable)
        descendants(review).single { it.contentDescription == "Edit" }.performClick()
        assertEquals(View.VISIBLE, bar.visibility)
        assertEquals(View.VISIBLE, keys.visibility)
        assertTrue(review.editor.isFocusableInTouchMode)
        assertTrue(review.editor.isCursorVisible)
        measure()
        assertEquals(normalHeight + (64 * density).toInt(), root.height)
        review.editor.setSelection(0, review.editor.length())
        review.connection.commitText("ថ្ងៃនេះ", 1)
        descendants(review).single { it.contentDescription == "Done" }.performClick()
        measure()
        assertEquals(normalHeight, root.height)
        assertEquals(normalHeight, review.height)
        assertEquals("ថ្ងៃនេះ", review.editor.text.toString())
        assertFalse(review.editor.isFocusable)
        assertEquals(View.INVISIBLE, content.visibility)
        descendants(review).single { it.contentDescription == "Cancel" }.performClick()
        assertNull(review.parent)
        assertEquals(View.VISIBLE, content.visibility)
        measure()
        assertEquals(normalHeight, root.height)
        assertEquals(View.VISIBLE, bar.visibility)
        assertEquals(View.VISIBLE, keys.visibility)

        // Cancelling directly from review must restore the keyboard too.
        show.invoke(service, Transcript("សួស្តី"))
        descendants(root.getChildAt(1)).single { it.contentDescription == "Cancel" }.performClick()
        assertEquals(View.VISIBLE, content.visibility)
        assertEquals(View.VISIBLE, bar.visibility)
        assertEquals(View.VISIBLE, keys.visibility)
    }

    @Test fun tappingTranscriptEnablesCorrectionsWithoutInserting() {
        var edits = 0
        var inserted = false
        val review = DictationReview(RuntimeEnvironment.getApplication(), "សួស្តី", {},
            { inserted = true }, {}, { edits++ })
        review.editor.performClick()
        review.editor.performClick()
        assertEquals(1, edits)
        assertTrue(review.editor.isCursorVisible)
        assertFalse(inserted)
    }

    @Test fun reviewFitsNarrowScreensAndUsesAvailableTranscriptHeight() {
        L10n.khmer = false
        val context = RuntimeEnvironment.getApplication()
        val density = context.resources.displayMetrics.density
        for (widthDp in listOf(320, 640)) {
            fun measured(text: String): DictationReview {
                val review = DictationReview(context, text, {}, {}, {})
                review.measure(View.MeasureSpec.makeMeasureSpec((widthDp * density).toInt(), View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec((280 * density).toInt(), View.MeasureSpec.EXACTLY))
                review.layout(0, 0, review.measuredWidth, review.measuredHeight)
                val insert = descendants(review).filterIsInstance<TextView>().single { it.text.toString() == "Insert" }
                assertTrue(insert.width >= 48 * density)
                assertTrue(insert.height >= 48 * density)
                assertTrue(insert.right <= (insert.parent as View).width)
                return review
            }
            val short = measured("សួស្តី")
            val long = measured("សួស្តី\nថ្ងៃនេះ\nសួស្តី")
            assertEquals(short.height, long.height)
            assertEquals((280 * density).toInt(), long.height)
            assertTrue(long.editor.height > 160 * density)
        }
    }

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

    @Test fun doubtfulWordIsUnderlinedAndTappingAnAlternativeReplacesIt() {
        L10n.khmer = false
        val review = DictationReview(RuntimeEnvironment.getApplication(), "ខ្ញុំ ទៅ សាលា", {}, {}, {},
            doubts = listOf(Doubt(9, 13, listOf("សាល", "សាលារៀន"))))
        val spans = review.editor.text.getSpans(0, review.editor.text.length, android.text.style.UnderlineSpan::class.java)
        assertEquals(1, spans.size)
        assertEquals(9, review.editor.text.getSpanStart(spans[0]))
        val chips = descendants(review).filterIsInstance<TextView>().filter { it.text == "សាលារៀន" }
        assertTrue("alternatives stay hidden until the word is tapped", chips.isEmpty() || !chips[0].isShown)
        review.tapAt(10)
        val chip = descendants(review).filterIsInstance<TextView>().first { it.text == "សាលារៀន" }
        chip.performClick()
        assertEquals("ខ្ញុំ ទៅ សាលារៀន", review.editor.text.toString())
        assertTrue(review.editor.text.getSpans(0, review.editor.text.length, android.text.style.UnderlineSpan::class.java).isEmpty())
    }
}
