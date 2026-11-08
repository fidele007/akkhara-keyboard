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
    private val titlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = 15 * resources.displayMetrics.scaledDensity
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    }
    private val subtitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = 11 * resources.displayMetrics.scaledDensity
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
    var expanded = false
        set(value) { field = value; invalidate() }
    private val chevron = context.getDrawable(R.drawable.ic_expand_more)!!.mutate()
    private var pressedMore = false
    private val moreWidth get() = if (extras.isNotEmpty() && !showsPaste) 40 * density else 0f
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
    internal val showsPaste: Boolean get() = pasteLabel != null && atLineStart

    fun setPasteOffer(label: String?, before: String, kind: PasteKind = PasteKind.TEXT,
                     preview: String? = null, onPaste: () -> Unit) {
        pasteLabel = label
        pastePreview = if (label == null) null else preview?.take(512)?.replace(PREVIEW_SPACES, " ")?.trim()?.takeIf { it.isNotEmpty() }
        pasteKind = kind
        atLineStart = before.isEmpty() || before.lastOrNull() in listOf('\n', '\r')
        this.onPaste = onPaste
        updatePasteAccessibility()
        invalidate()
    }

    private fun updatePasteAccessibility() {
        if (showsPaste != wasShowingPaste) {
            revealAnimator?.cancel()
            if (showsPaste && ValueAnimator.areAnimatorsEnabled()) {
                revealAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                    duration = 450
                    interpolator = OvershootInterpolator(1.5f)
                    addUpdateListener { reveal = it.animatedValue as Float; invalidate() }
                    start()
                }
            } else reveal = 1f
            wasShowingPaste = showsPaste
        }
        isClickable = showsPaste
        contentDescription = if (showsPaste) pasteLabel else null
        importantForAccessibility = if (showsPaste) IMPORTANT_FOR_ACCESSIBILITY_YES else IMPORTANT_FOR_ACCESSIBILITY_AUTO
    }

    override fun getAccessibilityClassName(): CharSequence =
        if (showsPaste) android.widget.Button::class.java.name else super.getAccessibilityClassName()

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (showsPaste) info.text = pastePreview
    }

    override fun performClick(): Boolean {
        super.performClick()
        if (!showsPaste) return false
        onPaste?.invoke()
        return true
    }

    fun set(words: List<String>, quote: String? = null, highlight: String? = null) {
        this.words = words.take(SLOTS)
        this.extras = words.drop(SLOTS)
        this.quote = quote
        this.highlight = highlight
        if (expanded) onExpand()   // new candidates close the panel of the old ones
        updatePasteAccessibility()
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), (48 * density).toInt())
    }

    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(colours.plate)
        if (showsPaste) {
            drawPasteChip(canvas)
            return
        }
        val slot = (width - moreWidth) / SLOTS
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
            // The correction space applies sits in a pill; a pressed word gets one too.
            val chosen = word == highlight
            if (chosen || i == pressed) {
                pill.color = if (i == pressed) colours.pressed else colours.special
                canvas.drawRoundRect(i * slot + 4 * density, 5 * density, (i + 1) * slot - 4 * density,
                    height - 5 * density, height / 2f, height / 2f, pill)
            }
            paint.color = if (i == pressed) colours.onPressed else if (chosen) colours.onSpecial else colours.plateText
            val face = if (khmerTypeface != null && word.any { it in '\u1780'..'\u17FF' }) khmerTypeface!! else Typeface.DEFAULT
            paint.typeface = if (chosen) Typeface.create(face, Typeface.BOLD) else face
            val shown = if (word == quote) "“$word”" else word
            // A word shrinks to fit its slot; one still too long is centred and clipped at the
            // slot's edges, like the iOS bar's.
            val fullSize = paint.textSize
            paint.textSize = fullSize * (slot - 20 * density).div(paint.measureText(shown)).coerceIn(0.6f, 1f)
            val save = canvas.save()
            canvas.clipRect(i * slot, 0f, (i + 1) * slot, height.toFloat())
            canvas.drawText(shown, (i + 0.5f) * slot, height / 2f - (paint.descent() + paint.ascent()) / 2, paint)
            canvas.restoreToCount(save)
            // Hairlines at a clipped word's edges, so clipped neighbours don't run together.
            if (paint.measureText(shown) > slot) {
                divider.color = Color.argb(77, Color.red(colours.plateText), Color.green(colours.plateText), Color.blue(colours.plateText))
                for (x in floatArrayOf(i * slot, (i + 1) * slot)) {
                    canvas.drawLine(x, 10 * density, x, height - 10 * density, divider)
                }
            }
            paint.textSize = fullSize
        }
    }

    /** Akkhara watercolor-style badges in a compact chip with a copied-content preview. */
    private fun drawPasteChip(canvas: Canvas) {
        val title = t(pasteKind.title)
        val subtitle = pastePreview ?: t("Paste from clipboard")
        val textWidth = maxOf(titlePaint.measureText(title), subtitlePaint.measureText(subtitle))
        val chipWidth = minOf(width - 16 * density, 260 * density, textWidth + 58 * density).coerceAtLeast(0f)
        chipBounds.set((width - chipWidth) / 2, height / 2f - 18 * density,
            (width + chipWidth) / 2, height / 2f + 18 * density)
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
        titlePaint.color = colours.text
        subtitlePaint.color = colours.subText
        titlePaint.alpha = alpha
        subtitlePaint.alpha = alpha
        val titleMetrics = titlePaint.fontMetrics
        val subtitleMetrics = subtitlePaint.fontMetrics
        val totalHeight = titleMetrics.descent - titleMetrics.ascent + subtitleMetrics.descent - subtitleMetrics.ascent
        val titleBaseline = chipBounds.centerY() - totalHeight / 2 - titleMetrics.ascent
        canvas.drawText(TextUtils.ellipsize(title, titlePaint, available, TextUtils.TruncateAt.END).toString(),
            textLeft, titleBaseline, titlePaint)
        canvas.drawText(TextUtils.ellipsize(subtitle, subtitlePaint, available, TextUtils.TruncateAt.END).toString(),
            textLeft, titleBaseline + titleMetrics.descent - subtitleMetrics.ascent, subtitlePaint)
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
        val index = (event.x / ((width - moreWidth) / SLOTS)).toInt()
        val inMore = moreWidth > 0 && event.x >= width - moreWidth
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                pressedMore = inMore
                pressed = if (!inMore && index < words.size) index else -1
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
            }
            MotionEvent.ACTION_UP -> {
                removeCallbacks(hold)
                if (pressedMore && inMore) {
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    onExpand()
                }
                pressedMore = false
                if (pressed in words.indices) {
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    onPick(words[pressed])
                }
                pressed = -1
            }
            MotionEvent.ACTION_CANCEL -> { pressed = -1; removeCallbacks(hold) }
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
        /** How far (dp) a finger slides up on a word to list the rest. */
        private const val SLIDE_UP = 24
        private val PREVIEW_SPACES = Regex("\\s+")
    }
}
