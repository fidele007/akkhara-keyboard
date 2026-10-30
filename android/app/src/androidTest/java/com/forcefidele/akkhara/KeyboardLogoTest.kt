package com.forcefidele.akkhara

import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class KeyboardLogoTest {
    @Test
    fun logoDistinguishesTapsDownwardDragsAndCancelledGestures() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.runOnMainSync {
            val context = instrumentation.targetContext
            val density = context.resources.displayMetrics.density
            var taps = 0
            var dismissals = 0
            val logo = keyboardLogo(context, { taps++ }, { dismissals++ })
            val quick = QuickStrip(context, { taps++ }, { dismissals++ }, {}, {}, {})

            fun gesture(view: View, dx: Float, dy: Float, cancel: Boolean = false) {
                val now = SystemClock.uptimeMillis()
                val actions = listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE,
                    if (cancel) MotionEvent.ACTION_CANCEL else MotionEvent.ACTION_UP)
                actions.forEachIndexed { index, action ->
                    val event = MotionEvent.obtain(now, now + index * 50, action,
                        (24 + if (index == 0) 0f else dx) * density,
                        (24 + if (index == 0) 0f else dy) * density, 0)
                    view.dispatchTouchEvent(event)
                    event.recycle()
                }
                assertEquals(0f, view.translationY, 0f)
                assertEquals(1f, view.alpha, 0f)
            }

            // Both copies of the logo must dismiss, including after settings refresh.
            for (view in listOf(logo, quick.getChildAt(0))) {
                val priorTaps = taps
                val priorDismissals = dismissals
                gesture(view, 1f, 1f)
                assertEquals(priorTaps + 1, taps)
                gesture(view, 2f, 80f)
                assertEquals(priorDismissals + 1, dismissals)
                assertEquals(priorTaps + 1, taps)
                gesture(view, 80f, 2f)
                gesture(view, 2f, -80f)
                gesture(view, 2f, 16f)
                gesture(view, 2f, 80f, cancel = true)
                assertEquals(priorDismissals + 1, dismissals)
                assertEquals(priorTaps + 1, taps)
            }
            quick.refresh()
            gesture(quick.getChildAt(0), 0f, 80f)
            assertEquals(3, dismissals)
        }
    }
}
