package com.forcefidele.akkhara

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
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
    private val colours = KeyColours(context)
    private val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        textSize = 17 * resources.displayMetrics.scaledDensity
    }
    private val pill = Paint(Paint.ANTI_ALIAS_FLAG)

    /** The Khmer font chosen in the app; null for the system's. */
    var khmerTypeface: Typeface? = null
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
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), (48 * density).toInt())
    }

    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(colours.plate)
        val slot = width / SLOTS.toFloat()
        words.forEachIndexed { i, word ->
            // The correction space applies sits in a pill; a pressed word gets one too.
            val chosen = word == highlight
            if (chosen || i == pressed) {
                pill.color = if (i == pressed) colours.pressed else colours.special
                canvas.drawRoundRect(i * slot + 4 * density, 5 * density, (i + 1) * slot - 4 * density,
                    height - 5 * density, height / 2f, height / 2f, pill)
            }
            paint.color = if (i == pressed) colours.onPressed else if (chosen) colours.onSpecial else colours.text
            val face = if (khmerTypeface != null && word.any { it in '\u1780'..'\u17FF' }) khmerTypeface!! else Typeface.DEFAULT
            paint.typeface = if (chosen) Typeface.create(face, Typeface.BOLD) else face
            val shown = if (word == quote) "“$word”" else word
            val text = TextUtils.ellipsize(shown, paint, slot - 20 * density, TextUtils.TruncateAt.MIDDLE).toString()
            canvas.drawText(text, (i + 0.5f) * slot, height / 2f - (paint.descent() + paint.ascent()) / 2, paint)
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
