package com.forcefidele.akkhara

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.MotionEvent
import android.view.View
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 36], application = Application::class)
class PasteSuggestionTest {
    private fun bar(onPick: (String) -> Unit = {}) = SuggestionBar(RuntimeEnvironment.getApplication(), onPick = onPick)

    @Test fun pasteReturnsOnNewlineAfterTypingAndPasting() {
        var pastes = 0
        val bar = bar { fail("Paste must not select a word") }
        bar.set(listOf("hello", "world"))
        bar.setPasteOffer("Paste", "") { pastes++ }
        assertTrue(bar.showsPaste)
        assertEquals("Paste", bar.contentDescription)
        assertTrue(bar.performClick())
        assertEquals(1, pastes)
        bar.setPasteOffer("Paste", "pasted") { pastes++ }
        assertFalse(bar.showsPaste)
        bar.setPasteOffer("Paste", "pasted\n") { pastes++ }
        assertTrue(bar.showsPaste)
        bar.performClick()
        assertEquals(2, pastes)
    }

    @Test fun pasteShowsOnlyOnANewLine() {
        val bar = bar()
        bar.setPasteOffer("Paste", "unrecognized") {}
        bar.set(emptyList())
        assertFalse(bar.showsPaste)
        assertNull(bar.contentDescription)
        bar.setPasteOffer("Paste", "line one\n") {}
        bar.set(listOf("suggestion"))
        assertTrue(bar.showsPaste)
        bar.setPasteOffer(null, "") {}
        assertFalse(bar.showsPaste)
    }

    @Test fun previewsAreSingleLineAndDoNotChangeThePastedText() {
        val bar = bar()
        val original = "  សួស្តី\nHello\tworld  "
        var pasted = ""
        bar.setPasteOffer("Paste", "", preview = original) { pasted = original }
        assertEquals("សួស្តី Hello world", bar.pastePreview)
        val info = android.view.accessibility.AccessibilityNodeInfo.obtain()
        bar.onInitializeAccessibilityNodeInfo(info)
        assertEquals(bar.pastePreview, info.text.toString())
        bar.performClick()
        assertEquals(original, pasted)
        bar.setPasteOffer(null, "") {}
        assertNull(bar.pastePreview)
    }

    @Test fun onlyTheCenteredChipIsTappable() {
        val bar = bar()
        var pastes = 0
        bar.setPasteOffer("Paste", "", SuggestionBar.PasteKind.LINK) { pastes++ }
        bar.measure(View.MeasureSpec.makeMeasureSpec(800, View.MeasureSpec.EXACTLY), 0)
        bar.layout(0, 0, bar.measuredWidth, bar.measuredHeight)
        val bitmap = Bitmap.createBitmap(bar.width, bar.height, Bitmap.Config.ARGB_8888)
        bar.draw(Canvas(bitmap))
        fun tap(x: Float) {
            for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                val event = MotionEvent.obtain(0, 0, action, x, bar.height / 2f, 0)
                bar.onTouchEvent(event)
                event.recycle()
            }
        }
        tap(1f)
        assertEquals(0, pastes)
        tap(bar.width / 2f)
        assertEquals(1, pastes)
        bitmap.recycle()
    }

    @Test fun imageOfferIsAccessibleAndHandlesCrLf() {
        val bar = bar()
        bar.set(listOf("sentence opener"))
        bar.setPasteOffer("Paste image", "line\r\n") {}
        assertTrue(bar.showsPaste)
        assertEquals("Paste image", bar.contentDescription)
        assertEquals("android.widget.Button", bar.accessibilityClassName)
        bar.measure(View.MeasureSpec.makeMeasureSpec(600, View.MeasureSpec.EXACTLY), 0)
        assertTrue(bar.measuredHeight >= 48)
    }

    @Test fun freshCopyTakesTheFirstFreeSlotMidSentence() {
        var pastes = 0
        val picked = mutableListOf<String>()
        val bar = bar { picked += it }
        bar.set(listOf("hello", "world"))
        bar.setPasteOffer("Paste", "typing", inline = true) { pastes++ }
        assertTrue(bar.showsInlinePaste)
        assertFalse(bar.showsPaste)
        bar.measure(View.MeasureSpec.makeMeasureSpec(900, View.MeasureSpec.EXACTLY), 0)
        bar.layout(0, 0, bar.measuredWidth, bar.measuredHeight)
        bar.draw(Canvas(Bitmap.createBitmap(bar.width, bar.height, Bitmap.Config.ARGB_8888)))
        fun tap(x: Float) {
            for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                val event = MotionEvent.obtain(0, 0, action, x, bar.height / 2f, 0)
                bar.onTouchEvent(event)
                event.recycle()
            }
        }
        // A word keeps its slot; the chip sits in the free one after the words and only it pastes.
        tap(bar.width * 0.2f)
        assertEquals(0, pastes)
        assertEquals(listOf("hello"), picked)
        tap(bar.width * 0.8f)
        assertEquals(1, pastes)
        assertEquals("Paste must not select a word", listOf("hello"), picked)
        bar.set(listOf("a", "b", "c"))
        assertFalse(bar.showsInlinePaste)
        bar.set(listOf("a"))
        bar.setPasteOffer("Paste", "typing", inline = false) {}
        assertFalse(bar.showsInlinePaste)
    }
}
