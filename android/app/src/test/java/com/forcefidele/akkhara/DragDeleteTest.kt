package com.forcefidele.akkhara

import android.os.Looper
import android.view.MotionEvent
import android.view.View
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Duration

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class DragDeleteTest {
    @Test fun dragRestoresAndNeverRunsRepeatOrTap() {
        val steps = mutableListOf<Int>()
        var taps = 0
        var ended = 0
        val context = RuntimeEnvironment.getApplication()
        val key = KeyModel(JSONObject().put("action", "backspace").put("label", "Delete").put("repeats", true).put("width", 100))
        val view = KeyboardView(context, object : KeyboardView.Listener {
            override fun onKey(key: KeyModel) { taps++ }
            override fun onText(text: String) {}
            override fun onCursorDrag(steps: Int) {}
            override fun onLongPress(key: KeyModel) = false
            override fun onBeginDragDelete() = true
            override fun onDragDelete(characters: Int) { steps += characters }
            override fun onEndDragDelete() { ended++ }
        })
        val d = context.resources.displayMetrics.density
        view.setGrid(listOf(listOf(key)))
        view.measure(View.MeasureSpec.makeMeasureSpec((360*d).toInt(), View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec((64*d).toInt(), View.MeasureSpec.EXACTLY))
        view.layout(0, 0, view.measuredWidth, view.measuredHeight)
        fun send(action: Int, travel: Int) {
            val e = MotionEvent.obtain(0, 0, action, (300-travel)*d, 28*d, 0)
            view.onTouchEvent(e); e.recycle()
        }
        send(MotionEvent.ACTION_DOWN, 0)
        send(MotionEvent.ACTION_MOVE, 37)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
        send(MotionEvent.ACTION_MOVE, 13)
        send(MotionEvent.ACTION_MOVE, 0)
        send(MotionEvent.ACTION_UP, 0)
        assertEquals(listOf(3, 1, 0), steps)
        assertEquals(0, taps)
        assertEquals(1, ended)
        send(MotionEvent.ACTION_DOWN, 0)
        send(MotionEvent.ACTION_UP, 0)
        assertEquals(1, taps)
    }
}
