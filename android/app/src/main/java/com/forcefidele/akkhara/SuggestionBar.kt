package com.forcefidele.akkhara

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Color
import android.graphics.RectF
import android.graphics.Typeface
import android.text.TextPaint
import android.text.TextUtils
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.accessibility.AccessibilityNodeInfo
import android.view.animation.OvershootInterpolator

/**
 * Three candidates, as on iOS: the typed word in quotes when the next space
 * would correct it, and the correction space applies in bold.
 */
@SuppressLint("ViewConstructor")
class SuggestionBar(
    context: Context,
    /** Holding a word offers its other cases and forgetting it. */
    private val onHold: (String) -> Unit = {},
    /** Sliding up on a word lists the candidates that did not fit the three slots. */
    private val onMore: (List<String>) -> Unit = {},
    /** The chevron at the bar's end, shown when candidates are left over, opens or closes the panel listing them. */
    private val onExpand: () -> Unit = {},
    /** The plus after the candidates: the user wants to type the Khmer for the roman word herself. */
    private val onTeach: () -> Unit = {},
    private val onPick: (String) -> Unit,
) : View(context) {
    private val density = resources.displayMetrics.density
    private val colours = KeyColours(context)
    private val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        textSize = 17 * resources.displayMetrics.scaledDensity
    }
    private val pill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val divider = Paint().apply { strokeWidth = 1f }
    enum class PasteKind(val title: String, val icon: Int) {
        TEXT("Text", R.drawable.ic_clipboard_text_badge),
        LINK("Link", R.drawable.ic_clipboard_link_badge),
        IMAGE("Image", R.drawable.ic_clipboard_image_badge),
    }
    private var pasteKind = PasteKind.TEXT
    private val chipBounds = RectF()
    private val chipPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = 15 * resources.displayMetrics.scaledDensity
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    }
    private val pasteIcons = PasteKind.entries.associateWith { kind ->
        context.getDrawable(kind.icon)!!.mutate()
    }
    private var wasShowingPaste = false
    private var reveal = 1f
    private var revealAnimator: ValueAnimator? = null
    private var pressScale = 1f
    private var pressAnimator: ValueAnimator? = null


    /** The Khmer font chosen in the app; null for the system's. */
    var khmerTypeface: Typeface? = null
        set(value) { field = value; layoutSlots() }
    var expanded = false
        set(value) { field = value; invalidate() }
    private val chevron = context.getDrawable(R.drawable.ic_expand_more)!!.mutate()
    private var pressedMore = false
    private val moreWidth get() = if (extras.isNotEmpty() && !showsPaste) 40 * density else 0f
    /** The plus trails the candidates, ahead of the chevron (iOS: SuggestionBarView.setSuggestions canTeach). */
    var canTeach = false
        private set
    private val teachWidth get() = if (canTeach && !showsPaste && message == null) 44 * density else 0f
    /** Where each slot begins, and the last one's end. */
    private var edges = listOf(0f)
    private val padding = 20 * density
    private val plus = context.getDrawable(R.drawable.ic_add)!!.mutate()
    private var pressedTeach = false
    /** A line standing in for the candidates (iOS: showMessage); a tap on it calls [onMessageTap]. */
    private var message: String? = null
    private var onMessageTap: (() -> Unit)? = null
    private var all: List<String> = emptyList()
    private var words: List<String> = emptyList()
    private var extras: List<String> = emptyList()
    val extraWords: List<String> get() = extras
    private var downY = 0f
    private var quote: String? = null
    private var highlight: String? = null
    private var pressed = -1
    private var pasteLabel: String? = null
    internal var pastePreview: String? = null
        private set
    private var atLineStart = false
    private var onPaste: (() -> Unit)? = null
    private var pasteInline = false
    private var pressedPaste = false
    internal val showsPaste: Boolean get() = pasteLabel != null && atLineStart
    /** A fresh copy takes the first free slot, right after the suggestions, while one is free, so it never displaces a suggestion. */
    internal val showsInlinePaste: Boolean get() = pasteLabel != null && !atLineStart && pasteInline && all.size < SLOTS && !canTeach

    fun setPasteOffer(label: String?, before: String, kind: PasteKind = PasteKind.TEXT,
                     preview: String? = null, inline: Boolean = false, onPaste: () -> Unit) {
        pasteInline = inline
        pasteLabel = label
        pastePreview = if (label == null) null else preview?.take(512)?.replace(PREVIEW_SPACES, " ")?.trim()?.takeIf { it.isNotEmpty() }
        pasteKind = kind
        atLineStart = before.isEmpty() || before.lastOrNull() in listOf('\n', '\r')
        this.onPaste = onPaste
        layoutSlots()
        updatePasteAccessibility()
        invalidate()
    }

    private fun updatePasteAccessibility() {
        val offered = showsPaste || showsInlinePaste
        if (offered != wasShowingPaste) {
            revealAnimator?.cancel()
            if (offered && ValueAnimator.areAnimatorsEnabled()) {
                revealAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                    duration = 450
                    interpolator = OvershootInterpolator(1.5f)
                    addUpdateListener { reveal = it.animatedValue as Float; invalidate() }
                    start()
                }
            } else reveal = 1f
            wasShowingPaste = offered
        }
        isClickable = offered
        contentDescription = if (offered) pasteLabel else null
        importantForAccessibility = if (offered) IMPORTANT_FOR_ACCESSIBILITY_YES else IMPORTANT_FOR_ACCESSIBILITY_AUTO
    }

    override fun getAccessibilityClassName(): CharSequence =
        if (showsPaste || showsInlinePaste) android.widget.Button::class.java.name else super.getAccessibilityClassName()

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (showsPaste || showsInlinePaste) info.text = pastePreview
    }

    override fun performClick(): Boolean {
        super.performClick()
        if (!showsPaste && !showsInlinePaste) return false
        onPaste?.invoke()
        return true
    }

    fun showMessage(text: String, onTap: () -> Unit) {
        message = text
        onMessageTap = onTap
        all = emptyList(); canTeach = false
        layoutSlots()
        if (expanded) onExpand()
        invalidate()
    }

    fun set(words: List<String>, quote: String? = null, highlight: String? = null, canTeach: Boolean = false) {
        message = null
        this.canTeach = canTeach
        all = words
        this.quote = quote
        this.highlight = highlight
        layoutSlots()
        if (expanded) onExpand()   // new candidates close the panel of the old ones
        updatePasteAccessibility()
        invalidate()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) = layoutSlots()

    /** Khmer in the chosen font; the word space applies in bold. */
    private fun face(word: String): Typeface {
        val face = khmerTypeface?.takeIf { word.any { it in '\u1780'..'\u17FF' } } ?: Typeface.DEFAULT
        return if (word == highlight) Typeface.create(face, Typeface.BOLD) else face
    }

    private fun shown(word: String) = if (word == quote) "“$word”" else word

    /** Three words at their own size, or two when three don't fit: the third then waits behind the chevron. */
    private fun layoutSlots() {
        words = all.take(SLOTS)
        extras = all.drop(SLOTS)
        if (width == 0) return
        fun room() = width - moreWidth - teachWidth
        var natural = words.map { paint.typeface = face(it); paint.measureText(shown(it)) + padding }
        var slots = SLOTS
        if (words.size == SLOTS && natural.sum() > room()) {
            slots = SLOTS - 1
            words = all.take(slots)
            extras = all.drop(slots)
            natural = natural.take(slots)
        }
        // A free slot gives up its room, unless the paste chip sits in it.
        val free = if (showsInlinePaste) room() / SLOTS else 0f
        edges = slotWidths(natural + List(slots - words.size) { free }, room(), padding).runningFold(0f, Float::plus)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), (48 * density).toInt())
    }

    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(colours.plate)
        if (showsPaste) {
            drawPasteChip(canvas, 8 * density, width - 8 * density)
            return
        }
        message?.let { text ->
            paint.color = colours.plateText
            paint.typeface = khmerTypeface?.takeIf { text.any { it in '\u1780'..'\u17FF' } } ?: Typeface.DEFAULT
            val fullSize = paint.textSize
            paint.textSize = fullSize * (width - 24 * density).div(paint.measureText(text)).coerceIn(0.6f, 1f)
            canvas.drawText(text, width / 2f, height / 2f - (paint.descent() + paint.ascent()) / 2, paint)
            paint.textSize = fullSize
            return
        }
        if (teachWidth > 0) {
            val left = width - moreWidth - teachWidth
            val size = (24 * density).toInt()
            val cx = (left + teachWidth / 2).toInt()
            if (pressedTeach) {
                pill.color = colours.pressed
                canvas.drawRoundRect(left + 4 * density, 5 * density, left + teachWidth - 4 * density, height - 5 * density,
                    height / 2f, height / 2f, pill)
            }
            plus.setTint(if (pressedTeach) colours.onPressed else colours.plateText)
            plus.setBounds(cx - size / 2, (height - size) / 2, cx + size / 2, (height + size) / 2)
            plus.draw(canvas)
        }
        // Alone, the chip gets the bar's width like the line-start one; beside suggestions, one slot.
        if (showsInlinePaste) {
            if (words.isEmpty()) drawPasteChip(canvas, 8 * density, width - 8 * density)
            else drawPasteChip(canvas, edges[words.size] + 4 * density, edges[words.size + 1] - 4 * density)
        }
        if (moreWidth > 0) {
            chevron.setTint(colours.plateText)
            val size = (24 * density).toInt()
            val cx = (width - moreWidth / 2).toInt()
            chevron.setBounds(cx - size / 2, (height - size) / 2, cx + size / 2, (height + size) / 2)
            val save = canvas.save()
            if (expanded) canvas.rotate(180f, cx.toFloat(), height / 2f)
            chevron.draw(canvas)
            canvas.restoreToCount(save)
            divider.color = Color.argb(77, Color.red(colours.plateText), Color.green(colours.plateText), Color.blue(colours.plateText))
            canvas.drawLine(width - moreWidth, 10 * density, width - moreWidth, height - 10 * density, divider)
        }
        words.forEachIndexed { i, word ->
            val left = edges[i]
            val right = edges[i + 1]
            // The correction space applies sits in a pill; a pressed word gets one too.
            val chosen = word == highlight
            if (chosen || i == pressed) {
                pill.color = if (i == pressed) colours.pressed else colours.special
                canvas.drawRoundRect(left + 4 * density, 5 * density, right - 4 * density,
                    height - 5 * density, height / 2f, height / 2f, pill)
            }
            paint.color = if (i == pressed) colours.onPressed else if (chosen) colours.onSpecial else colours.plateText
            paint.typeface = face(word)
            val shown = shown(word)
            // A word shrinks to fit its slot; one still too long is centred and clipped at the
            // slot's edges, like the iOS bar's.
            val fullSize = paint.textSize
            paint.textSize = fullSize * (right - left - padding).div(paint.measureText(shown)).coerceIn(0.6f, 1f)
            val save = canvas.save()
            canvas.clipRect(left, 0f, right, height.toFloat())
            canvas.drawText(shown, (left + right) / 2, height / 2f - (paint.descent() + paint.ascent()) / 2, paint)
            canvas.restoreToCount(save)
            paint.textSize = fullSize
            // A hairline between words, left out beside the highlighted word's pill, like the iOS bar's.
            if (i > 0 && !chosen && words[i - 1] != highlight) {
                divider.color = Color.argb(77, Color.red(colours.plateText), Color.green(colours.plateText), Color.blue(colours.plateText))
                canvas.drawLine(left, 10 * density, left, height - 10 * density, divider)
            }
        }
    }

    /** Akkhara watercolor-style badges in a compact chip with a copied-content preview. */
    private fun drawPasteChip(canvas: Canvas, left: Float, right: Float) {
        val label = pastePreview ?: t(pasteKind.title)
        // The chosen Khmer font for Khmer text, the usual chip face otherwise.
        chipPaint.typeface = khmerTypeface?.takeIf { label.any { it in '\u1780'..'\u17FF' } }
            ?: Typeface.create("sans-serif-medium", Typeface.NORMAL)
        val chipWidth = minOf(right - left, 200 * density, chipPaint.measureText(label) + 58 * density).coerceAtLeast(0f)
        val centre = (left + right) / 2
        chipBounds.set(centre - chipWidth / 2, height / 2f - 18 * density,
            centre + chipWidth / 2, height / 2f + 18 * density)
        val save = canvas.save()
        val scale = (0.8f + 0.2f * reveal) * pressScale
        canvas.scale(scale, scale, chipBounds.centerX(), chipBounds.centerY())
        val alpha = (reveal.coerceIn(0f, 1f) * 255).toInt()
        // A subtle light-mode shadow; Android's keyboard theme supplies the surface colours.
        if (!isDark(context)) {
            pill.color = Color.argb((alpha * 0.08f).toInt(), 0, 0, 0)
            canvas.drawRoundRect(chipBounds.left - density, chipBounds.top + density,
                chipBounds.right + density, chipBounds.bottom + 2 * density, 13 * density, 13 * density, pill)
        }
        pill.color = colours.key
        pill.alpha = alpha
        canvas.drawRoundRect(chipBounds, 12 * density, 12 * density, pill)
        val tile = RectF(chipBounds.left + 4 * density, chipBounds.top + 4 * density,
            chipBounds.left + 32 * density, chipBounds.top + 32 * density)
        pill.alpha = 255
        val icon = pasteIcons.getValue(pasteKind)
        icon.setBounds(tile.left.toInt(), tile.top.toInt(), tile.right.toInt(), tile.bottom.toInt())
        icon.alpha = alpha
        icon.draw(canvas)
        val textLeft = tile.right + 10 * density
        val available = (chipBounds.right - 16 * density - textLeft).coerceAtLeast(0f)
        chipPaint.color = colours.text
        chipPaint.alpha = alpha
        val metrics = chipPaint.fontMetrics
        canvas.drawText(TextUtils.ellipsize(label, chipPaint, available, TextUtils.TruncateAt.END).toString(),
            textLeft, chipBounds.centerY() - (metrics.ascent + metrics.descent) / 2, chipPaint)
        canvas.restoreToCount(save)
    }

    private fun animatePress(scale: Float) {
        pressAnimator?.cancel()
        if (!ValueAnimator.areAnimatorsEnabled()) { pressScale = scale; return }
        pressAnimator = ValueAnimator.ofFloat(pressScale, scale).apply {
            duration = 120
            addUpdateListener { pressScale = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    override fun onDetachedFromWindow() {
        revealAnimator?.cancel()
        pressAnimator?.cancel()
        super.onDetachedFromWindow()
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (showsPaste) {
            when (event.actionMasked) {
                // The visible capsule is 36dp tall; its touch target uses the full 48dp row.
                MotionEvent.ACTION_DOWN -> {
                    pressed = if (event.x in chipBounds.left..chipBounds.right) 0 else -1
                    if (pressed == 0) animatePress(0.95f)
                }
                MotionEvent.ACTION_MOVE -> if (event.x !in chipBounds.left..chipBounds.right || event.y !in 0f..height.toFloat()) {
                    pressed = -1
                    animatePress(1f)
                }
                MotionEvent.ACTION_UP -> {
                    if (pressed == 0) {
                        performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                        performClick()
                    }
                    pressed = -1
                    animatePress(1f)
                }
                MotionEvent.ACTION_CANCEL -> { pressed = -1; animatePress(1f) }
            }
            invalidate()
            return true
        }
        if (message != null) {
            if (event.actionMasked == MotionEvent.ACTION_UP) {
                performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                onMessageTap?.invoke()
            }
            return true
        }
        val index = edges.drop(1).count { event.x >= it }
        val inMore = moreWidth > 0 && event.x >= width - moreWidth
        val inTeach = teachWidth > 0 && !inMore && event.x >= width - moreWidth - teachWidth
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                pressedTeach = inTeach
                pressedPaste = showsInlinePaste && if (words.isEmpty()) event.x in chipBounds.left..chipBounds.right else index == words.size
                pressedMore = inMore
                pressed = if (!inMore && !inTeach && index < words.size) index else -1
                downY = event.y
                removeCallbacks(hold)
                if (pressed >= 0) postDelayed(hold, ViewConfiguration.getLongPressTimeout().toLong())
            }
            MotionEvent.ACTION_MOVE -> {
                if (pressed >= 0 && extras.isNotEmpty() && downY - event.y > SLIDE_UP * density) {
                    pressed = -1
                    removeCallbacks(hold)
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    onMore(extras)
                } else if (index != pressed) { pressed = -1; removeCallbacks(hold) }
                if (pressedTeach && !inTeach) pressedTeach = false
            }
            MotionEvent.ACTION_UP -> {
                removeCallbacks(hold)
                if (pressedMore && inMore) {
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    onExpand()
                }
                pressedMore = false
                if (pressedTeach && inTeach) {
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    onTeach()
                }
                pressedTeach = false
                if (pressedPaste && (words.isEmpty() || index == words.size)) {
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    performClick()
                }
                pressedPaste = false
                if (pressed in words.indices) {
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    onPick(words[pressed])
                }
                pressed = -1
            }
            MotionEvent.ACTION_CANCEL -> { pressed = -1; pressedPaste = false; pressedTeach = false; removeCallbacks(hold) }
        }
        invalidate()
        return true
    }

    private val hold = Runnable {
        val word = words.getOrNull(pressed) ?: return@Runnable
        pressed = -1
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        invalidate()
        onHold(word)
    }

    companion object {
        const val SLOTS = 3

        /**
         * Equal slots, except that a word too long for one takes the room the others can spare.
         * When all are too long together, the text (all but [padding]) shrinks alike. iOS: SuggestionBarView.slotWidths.
         */
        fun slotWidths(natural: List<Float>, room: Float, padding: Float): List<Float> {
            if (natural.sum() > room) {
                val scale = (room - padding * natural.size) / (natural.sum() - padding * natural.size)
                return natural.map { padding + (it - padding) * scale }
            }
            var share = room / natural.size
            while (true) {
                val (long, short) = natural.partition { it > share }
                val next = if (short.isEmpty()) share else (room - long.sum()) / short.size
                if (next >= share) return natural.map { maxOf(it, share) }
                share = next
            }
        }
        /** How far (dp) a finger slides up on a word to list the rest. */
        private const val SLIDE_UP = 24
        private val PREVIEW_SPACES = Regex("\\s+")
    }
}
