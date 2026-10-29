package com.forcefidele.akkhara

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.text.TextPaint
import android.text.TextUtils
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View

/**
 * Three candidates, as on iOS: the typed word in quotes when the next space
 * would correct it, and the correction space applies in bold.
 */
@SuppressLint("ViewConstructor")
class SuggestionBar(context: Context, private val onPick: (String) -> Unit) : View(context) {
    private val density = resources.displayMetrics.density
    private val dark = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    private val plate = if (dark) Color.rgb(0x1B, 0x1B, 0x1D) else Color.rgb(0xDF, 0xDF, 0xE5)
    private val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        textSize = 17 * resources.displayMetrics.scaledDensity
        color = if (dark) Color.WHITE else Color.BLACK
    }
    private val divider = Paint().apply { color = if (dark) Color.argb(60, 255, 255, 255) else Color.argb(50, 0, 0, 0) }
    private val pressedFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = if (dark) Color.argb(50, 255, 255, 255) else Color.argb(40, 0, 0, 0)
    }

    private var words: List<String> = emptyList()
    private var quote: String? = null
    private var highlight: String? = null
    private var pressed = -1

    fun set(words: List<String>, quote: String? = null, highlight: String? = null) {
        this.words = words.take(SLOTS)
        this.quote = quote
        this.highlight = highlight
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), (44 * density).toInt())
    }

    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(plate)
        val slot = width / SLOTS.toFloat()
        words.forEachIndexed { i, word ->
            if (i == pressed) canvas.drawRoundRect(i * slot + 2 * density, 4 * density, (i + 1) * slot - 2 * density,
                height - 4 * density, 8 * density, 8 * density, pressedFill)
            paint.typeface = if (word == highlight) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            val shown = if (word == quote) "“$word”" else word
            val text = TextUtils.ellipsize(shown, paint, slot - 12 * density, TextUtils.TruncateAt.MIDDLE).toString()
            canvas.drawText(text, (i + 0.5f) * slot, height / 2f - (paint.descent() + paint.ascent()) / 2, paint)
            if (i > 0) canvas.drawRect(i * slot, height * 0.3f, i * slot + density, height * 0.7f, divider)
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        val index = (event.x / (width / SLOTS.toFloat())).toInt()
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> pressed = if (index < words.size) index else -1
            MotionEvent.ACTION_MOVE -> if (index != pressed) pressed = -1
            MotionEvent.ACTION_UP -> {
                if (pressed in words.indices) {
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    onPick(words[pressed])
                }
                pressed = -1
            }
            MotionEvent.ACTION_CANCEL -> pressed = -1
        }
        invalidate()
        return true
    }

    companion object {
        const val SLOTS = 3
    }
}
