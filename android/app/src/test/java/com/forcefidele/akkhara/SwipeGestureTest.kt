package com.forcefidele.akkhara

import android.view.MotionEvent
import android.view.View
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34, 36])
class SwipeGestureTest {
    private class Fixture(enabled: Boolean = true) {
        val texts = mutableListOf<String>()
        val swipes = mutableListOf<List<FloatArray>>()
        val keyboard = KeyboardView(RuntimeEnvironment.getApplication(), object : KeyboardView.Listener {
            override fun onKey(key: KeyModel) { texts += key.text!! }
            override fun onText(text: String) { texts += text }
            override fun onCursorDrag(steps: Int) {}
            override fun onLongPress(key: KeyModel) = false
            override fun onSwipe(path: List<FloatArray>, start: KeyModel, taps: List<FloatArray>, strokes: List<List<FloatArray>>, fingers: Int, turns: Boolean, touches: List<List<FloatArray>>) { swipes += path }
        }).apply { swipeEnabled = enabled }
        private val rows = listOf("ឆឹេរតយុិោផ", "ាសដថងហ្កល់", "ឋខចវបនមើ").map { row ->
            row.map { char -> KeyModel(JSONObject().put("label", "$char").put("text", "$char")
                .put("action", "character").put("sub", "ំ").put("width", 10)) }
        }
        val m get() = rows[2][6].rect
        val vowel get() = rows[0][7].rect
        val n get() = rows[2][5].rect
        var time = 0L
        init {
            keyboard.setGrid(rows)
            val density = keyboard.resources.displayMetrics.density
            keyboard.measure(View.MeasureSpec.makeMeasureSpec((360 * density).toInt(), View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec((176 * density).toInt(), View.MeasureSpec.EXACTLY))
            keyboard.layout(0, 0, keyboard.measuredWidth, keyboard.measuredHeight)
        }
        fun send(action: Int, x: Float, y: Float) {
            time += 16
            val event = MotionEvent.obtain(0, time, action, x, y, 0)
            keyboard.onTouchEvent(event)
            event.recycle()
        }
        fun start() = send(MotionEvent.ACTION_DOWN, m.centerX(), m.centerY())
        fun up() = send(MotionEvent.ACTION_MOVE, vowel.centerX(), vowel.centerY())
    }
    @Test fun minPromotesAfterTurningAndPreservesTheVowelInItsPath() {
        val f = Fixture()
        f.start()
        f.up()
        assertTrue(f.texts.isEmpty())
        f.send(MotionEvent.ACTION_MOVE, f.n.centerX(), f.vowel.centerY() + f.m.height() * 0.6f)
        f.send(MotionEvent.ACTION_MOVE, f.n.centerX(), f.n.centerY())
        f.send(MotionEvent.ACTION_UP, f.n.centerX(), f.n.centerY())
        assertTrue(f.texts.isEmpty())
        val path = f.swipes.single()
        assertEquals(f.m.centerY(), path.first()[1])
        assertTrue(path.any { it[1] == f.vowel.centerY() })
        assertEquals(f.n.centerY(), path.last()[1])
    }
    @Test fun shortFlickAndSmallReboundStillTypeSubscript() {
        for (rebound in listOf(0f, 0.15f)) {
            val f = Fixture()
            f.start()
            val top = f.m.centerY() - f.m.height() * 0.8f
            f.send(MotionEvent.ACTION_MOVE, f.m.centerX(), top)
            f.send(MotionEvent.ACTION_MOVE, f.m.centerX(), top + f.m.height() * rebound)
            f.send(MotionEvent.ACTION_UP, f.m.centerX(), top)
            assertEquals(listOf("្ម"), f.texts)
            assertTrue(f.swipes.isEmpty())
        }
    }
    @Test fun dragOntoTheLetterAboveSwipes() {
        val f = Fixture()
        f.start()
        val y = f.m.centerY() - f.m.height() * 1.1f
        f.send(MotionEvent.ACTION_MOVE, f.m.centerX(), y)
        f.send(MotionEvent.ACTION_UP, f.m.centerX(), y)
        assertTrue(f.texts.isEmpty())
        assertEquals(1, f.swipes.size)
    }
    @Test fun swipeDisabledKeepsFlickBehaviorEvenAfterATurn() {
        val f = Fixture(enabled = false)
        f.start()
        f.up()
        f.send(MotionEvent.ACTION_MOVE, f.n.centerX(), f.n.centerY())
        f.send(MotionEvent.ACTION_UP, f.n.centerX(), f.n.centerY())
        assertEquals(listOf("្ម"), f.texts)
        assertTrue(f.swipes.isEmpty())
    }
}
