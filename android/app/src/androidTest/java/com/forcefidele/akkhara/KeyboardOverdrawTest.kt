package com.forcefidele.akkhara

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.view.View
import android.view.View.MeasureSpec
import android.widget.LinearLayout
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The keys must stay inside their own bounds. The IME's parents set clipChildren = false
 * (key previews rise over the bar), so a view that fills its canvas with drawColor paints
 * over the bar above it: the logo, mic and suggestions vanished with an opaque plate.
 */
@RunWith(AndroidJUnit4::class)
class KeyboardOverdrawTest {
    @Test
    fun keysDoNotPaintOverTheBarAboveThem() {
        val inst = InstrumentationRegistry.getInstrumentation()
        inst.runOnMainSync {
            val context = inst.targetContext
            val density = context.resources.displayMetrics.density
            val barHeight = (48 * density).toInt()
            val listener = object : KeyboardView.Listener {
                override fun onKey(key: KeyModel) {}
                override fun onText(text: String) {}
                override fun onCursorDrag(steps: Int) {}
                override fun onLongPress(key: KeyModel) = false
            }
            val bar = View(context).apply { setBackgroundColor(Color.MAGENTA) }
            val keys = KeyboardView(context, listener).apply {
                setGrid(listOf(listOf(KeyModel(JSONObject().put("label", "a").put("text", "a").put("width", 100)))))
            }
            val root = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                clipChildren = false
                addView(bar, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, barHeight))
                addView(keys, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))
            }
            root.measure(MeasureSpec.makeMeasureSpec(1080, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            root.layout(0, 0, root.measuredWidth, root.measuredHeight)
            val bitmap = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888)
            root.draw(Canvas(bitmap))
            assertEquals("the bar survives the keys' drawing", Color.MAGENTA, bitmap.getPixel(root.width / 2, barHeight / 2))
        }
    }
}
