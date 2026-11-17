package com.forcefidele.akkhara

import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34, 36])
class KeyboardLayoutTest {
    @Test
    fun constrainedWindowKeepsBottomRowVisibleAndTappableAfterInsetsChange() {
        val context = RuntimeEnvironment.getApplication()
        val density = context.resources.displayMetrics.density
        var tapped: KeyModel? = null
        val keyboard = KeyboardView(context, object : KeyboardView.Listener {
            override fun onKey(key: KeyModel) { tapped = key }
            override fun onText(text: String) {}
            override fun onCursorDrag(steps: Int) {}
            override fun onLongPress(key: KeyModel) = false
        })
        val keysArea = FrameLayout(context).apply { addView(keyboard) }
        val container = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            addView(View(context), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, (48 * density).toInt()))
            addView(keysArea)
        }
        for (count in listOf(4, 5)) {
            val grid = List(count) { row ->
                listOf(KeyModel(JSONObject().put("label", "$row").put("text", "$row")
                    .put("action", "character").put("width", 100)))
            }
            keyboard.setGrid(grid)
            val preferred = ((count * if (count > 4) 46 else 56) + 8) * density
            for (widthDp in listOf(411, 826)) {
                // Simulate a retained window height while the control row is inserted.
                // Exercise showing, hiding, and showing that row again, without recreating keys.
                for (bottomDp in listOf(48, 0, 48, 0)) {
                    container.setPadding(0, 0, 0, (bottomDp * density).toInt())
                    container.measure(exact((widthDp * density).toInt()), atMost((preferred + 48 * density).toInt()))
                    container.layout(0, 0, container.measuredWidth, container.measuredHeight)
                    val last = grid.last().single()
                    val visibleBottom = container.height - container.paddingBottom
                    assertTrue("Bottom key must fit above the controls",
                        keysArea.top + keyboard.top + last.rect.bottom <= visibleBottom + 1)
                    assertTrue("Keys must fit inside their view", last.rect.bottom <= keyboard.height + 1)
                    if (bottomDp == 0) assertEquals("Normal key height must return", preferred.toInt(), keyboard.height)
                    tapped = null
                    for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                        val event = MotionEvent.obtain(0, 1, action, last.rect.centerX(), last.rect.centerY(), 0)
                        keyboard.onTouchEvent(event)
                        event.recycle()
                    }
                    assertSame("Bottom row must remain tappable", last, tapped)
                }
                container.setPadding(0, 0, 0, (48 * density).toInt())
                container.measure(exact((widthDp * density).toInt()), atMost((preferred + 96 * density).toInt()))
                container.layout(0, 0, container.measuredWidth, container.measuredHeight)
                assertEquals("Roomy windows must preserve the preferred key height", preferred.toInt(), keyboard.height)
            }
        }
    }

    private fun exact(size: Int) = View.MeasureSpec.makeMeasureSpec(size, View.MeasureSpec.EXACTLY)
    private fun atMost(size: Int) = View.MeasureSpec.makeMeasureSpec(size, View.MeasureSpec.AT_MOST)
}
