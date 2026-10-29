package com.forcefidele.akkhara

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.max

/** One key of the engine's grid (Engine.swift's Key.json). */
class KeyModel(json: JSONObject) {
    val label: String = json.optString("label")
    val width = json.optDouble("width", 10.0).toFloat()
    val special = json.optBoolean("special")
    val repeats = json.optBoolean("repeats")
    val fontScale = json.optDouble("fontScale", 1.0).toFloat()
    val gapBefore = json.optDouble("gapBefore", 0.0).toFloat()
    val gapAfter = json.optDouble("gapAfter", 0.0).toFloat()
    val sub: String? = json.optString("sub").ifEmpty { null }
    val alternates: List<String> = json.optJSONArray("alternates")?.strings() ?: emptyList()
    val icon: String? = json.optString("icon").ifEmpty { null }
    val action: String = json.optString("action")
    val text: String? = json.optString("text").ifEmpty { null }
    val rect = RectF()

    /** What holding the key offers: its sub-label first, then the rest. */
    val held: List<String> get() = listOfNotNull(sub) + alternates.filter { it != sub }

    /** Key.flickText: up on a consonant types its subscript, otherwise the sub-label. */
    fun flickText(downward: Boolean, subscripts: Boolean): String? {
        val code = text?.singleOrNull()?.code
        if (!downward && subscripts && code != null && code in 0x1780..0x17A2) return "្$text"
        return sub
    }
}

/**
 * The keys, drawn and touched. Taps land on finger up (or when the next
 * finger comes down, for fast two-thumb typing); a vertical flick types the
 * key's flick text, holding shows its alternates, and dragging the space bar
 * moves the cursor.
 */
@SuppressLint("ViewConstructor")
class KeyboardView(context: Context, private val listener: Listener) : View(context) {
    interface Listener {
        fun onKey(key: KeyModel)
        fun onText(text: String)
        fun onCursorDrag(steps: Int)
        fun onLongPress(key: KeyModel): Boolean
    }

    private val density = resources.displayMetrics.density
    private val scaled = resources.displayMetrics.scaledDensity
    private var rows: List<List<KeyModel>> = emptyList()
    var capsLocked = false
    var subscriptFlicks = true

    /** The language the space bar names. */
    var spaceLabel = ""

    private val colours = KeyColours(context)
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val shadow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        setShadowLayer(3 * density, 0f, density, Color.argb(50, 0, 0, 0))
    }
    private val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private val subPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER; color = colours.subText }
    private val radius = 10 * density
    private val icons = mutableMapOf<Int, android.graphics.drawable.Drawable>()
    private val rowHeight get() = (if (rows.size > 4) 50 else 56) * density

    private enum class State { TAP, FLICK, POPUP, DRAG, REPEAT, DONE }

    private inner class Touch(val key: KeyModel, val x: Float, val y: Float) {
        var state = State.TAP
        var flick: String? = null
        var popup: List<String> = emptyList()
        var popupIndex = 0
        var dragged = 0
        val hold = Runnable { held(this) }
        val repeat: Runnable = object : Runnable {
            override fun run() {
                listener.onKey(key)
                postDelayed(this, 50)
            }
        }
    }

    private val touches = mutableMapOf<Int, Touch>()

    fun setGrid(grid: List<List<KeyModel>>) {
        val resized = grid.size != rows.size
        rows = grid
        if (resized) requestLayout()
        layoutKeys()
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), (rows.size * rowHeight + 8 * density).toInt())
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) = layoutKeys()

    /** Widths are percentages of the row, as on iOS; short rows are centred. */
    private fun layoutKeys() {
        if (width == 0) return
        val unit = width / 100f
        rows.forEachIndexed { r, row ->
            val total = row.sumOf { (it.gapBefore + it.width + it.gapAfter).toDouble() }.toFloat()
            var x = max(0f, (100f - total) / 2) * unit
            val top = 4 * density + r * rowHeight
            for (key in row) {
                x += key.gapBefore * unit
                key.rect.set(x, top, x + key.width * unit, top + rowHeight)
                x += (key.width + key.gapAfter) * unit
            }
        }
    }

    private fun keyAt(x: Float, y: Float): KeyModel? {
        val row = rows.getOrNull(((y - 4 * density) / rowHeight).toInt().coerceIn(0, rows.size - 1)) ?: return null
        return row.minByOrNull { if (x < it.rect.left) it.rect.left - x else if (x > it.rect.right) x - it.rect.right else 0f }
    }

    private fun icon(key: KeyModel): Int? = when (key.icon) {
        "delete.left" -> R.drawable.ic_backspace
        "shift" -> R.drawable.ic_shift
        "shift.fill" -> if (capsLocked) R.drawable.ic_shift_lock_filled else R.drawable.ic_shift_filled
        "return" -> R.drawable.ic_keyboard_return
        "akkhara.grinning.face" -> R.drawable.ic_mood
        else -> null
    }

    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(colours.plate)
        val pressed = touches.values.map { it.key }.toSet()
        val inset = 3 * density
        val vInset = 4 * density
        for (row in rows) for (key in row) {
            val r = RectF(key.rect.left + inset, key.rect.top + vInset, key.rect.right - inset, key.rect.bottom - vInset)
            val down = key in pressed
            val enter = key.action == "enter"
            val shifted = key.icon == "shift.fill"
            val (background, foreground) = when {
                down -> colours.pressed to colours.onPressed
                enter -> colours.accent to colours.onAccent
                shifted -> colours.pressed to colours.onPressed
                key.special -> colours.special to colours.onSpecial
                else -> colours.key to colours.text
            }
            // Pressed keys and the action key go round: Material 3 Expressive's shape morph.
            val corner = if (down || enter) r.height() / 2 else radius
            fill.color = background
            if (!key.special && !down) canvas.drawRoundRect(r, corner, corner, shadow.apply { color = background })
            canvas.drawRoundRect(r, corner, corner, fill)
            val icon = icon(key)
            if (icon != null) {
                val drawable = icons.getOrPut(icon) { context.getDrawable(icon)!!.mutate() }
                val size = (24 * density).toInt()
                drawable.setBounds(r.centerX().toInt() - size / 2, r.centerY().toInt() - size / 2,
                    r.centerX().toInt() + size / 2, r.centerY().toInt() + size / 2)
                drawable.setTint(foreground)
                drawable.draw(canvas)
                continue
            }
            val space = key.action == "space"
            val text = when {
                space -> spaceLabel
                key.icon == "arrow.left.arrow.right" -> "ក/A"
                key.icon == "space" -> ""
                else -> key.label
            }
            labelPaint.color = if (space) colours.subText else foreground
            labelPaint.textSize = when {
                space -> 14f
                key.special -> 16f
                else -> 22f * key.fontScale.coerceAtLeast(0.6f)
            } * scaled
            val baseline = r.centerY() - (labelPaint.descent() + labelPaint.ascent()) / 2
            canvas.drawText(text, r.centerX(), baseline, labelPaint)
            key.sub?.let {
                subPaint.textSize = 11 * scaled
                canvas.drawText(it, r.right - 9 * density, r.top + 13 * density, subPaint)
            }
        }
        for (touch in touches.values) drawBubble(canvas, touch)
    }

    /** The preview above a pressed letter, or the hold popup. */
    private fun drawBubble(canvas: Canvas, touch: Touch) {
        val key = touch.key
        if (key.special || key.action != "character") return
        val items = if (touch.state == State.POPUP) touch.popup else listOf(touch.flick ?: key.text ?: return)
        val w = key.rect.width()
        val total = w * items.size
        val left = if (touch.state == State.POPUP) popupLeft(touch) else key.rect.left
        val bottom = key.rect.top + 4 * density
        val top = bottom - rowHeight * 1.1f
        fill.color = colours.popup
        shadow.color = colours.popup
        canvas.drawRoundRect(RectF(left, top, left + total, bottom), radius * 1.6f, radius * 1.6f, shadow)
        canvas.drawRoundRect(RectF(left, top, left + total, bottom), radius * 1.6f, radius * 1.6f, fill)
        items.forEachIndexed { i, item ->
            val cell = RectF(left + i * w, top, left + (i + 1) * w, bottom)
            labelPaint.color = colours.text
            if (touch.state == State.POPUP && i == touch.popupIndex) {
                fill.color = colours.accent
                cell.inset(4 * density, 4 * density)
                canvas.drawRoundRect(cell, cell.width() / 2, cell.width() / 2, fill)
                labelPaint.color = colours.onAccent
            }
            labelPaint.textSize = 26 * scaled
            canvas.drawText(item, cell.centerX(), cell.centerY() - (labelPaint.descent() + labelPaint.ascent()) / 2, labelPaint)
        }
    }

    private fun popupLeft(touch: Touch): Float =
        touch.key.rect.left.coerceAtMost(width - touch.key.rect.width() * touch.popup.size).coerceAtLeast(0f)

    private fun held(touch: Touch) {
        if (touch.state != State.TAP) return
        if (listener.onLongPress(touch.key)) {
            touch.state = State.DONE
        } else if (touch.key.action == "character" && touch.key.held.isNotEmpty()) {
            touch.popup = touch.key.held
            touch.popupIndex = 0
            touch.state = State.POPUP
            performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        }
        invalidate()
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                // Rollover: a new finger lands the taps still held.
                for (other in touches.values) if (other.state == State.TAP) finish(other)
                val i = event.actionIndex
                val key = keyAt(event.getX(i), event.getY(i)) ?: return true
                val touch = Touch(key, event.getX(i), event.getY(i))
                touches[event.getPointerId(i)] = touch
                performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                if (key.repeats) {
                    touch.state = State.REPEAT
                    listener.onKey(key)
                    postDelayed(touch.repeat, 400)
                } else {
                    postDelayed(touch.hold, 350)
                }
                invalidate()
            }
            MotionEvent.ACTION_MOVE -> for (i in 0 until event.pointerCount) {
                val touch = touches[event.getPointerId(i)] ?: continue
                moved(touch, event.getX(i) - touch.x, event.getY(i) - touch.y, event.getX(i))
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> {
                touches.remove(event.getPointerId(event.actionIndex))?.let { finish(it) }
                invalidate()
            }
            MotionEvent.ACTION_CANCEL -> {
                touches.values.forEach { removeCallbacks(it.hold); removeCallbacks(it.repeat) }
                touches.clear()
                invalidate()
            }
        }
        return true
    }

    private fun moved(touch: Touch, dx: Float, dy: Float, x: Float) {
        val key = touch.key
        when (touch.state) {
            State.POPUP -> {
                val index = ((x - popupLeft(touch)) / key.rect.width()).toInt().coerceIn(0, touch.popup.size - 1)
                if (index != touch.popupIndex) { touch.popupIndex = index; invalidate() }
            }
            State.TAP, State.FLICK -> {
                if (key.action == "space" && abs(dx) > 16 * density && abs(dx) > abs(dy)) {
                    touch.state = State.DRAG
                    removeCallbacks(touch.hold)
                } else if (key.action == "character" && abs(dy) > max(key.rect.height() * 0.35f, 14 * density) && abs(dy) > abs(dx)) {
                    val flick = key.flickText(downward = dy > 0, subscripts = subscriptFlicks)
                    if (flick != null && (touch.state != State.FLICK || flick != touch.flick)) {
                        touch.state = State.FLICK
                        touch.flick = flick
                        removeCallbacks(touch.hold)
                        invalidate()
                    }
                }
            }
            State.DRAG -> {
                val steps = (dx / (10 * density)).toInt()
                if (steps != touch.dragged) { listener.onCursorDrag(steps - touch.dragged); touch.dragged = steps }
            }
            else -> {}
        }
    }

    private fun finish(touch: Touch) {
        removeCallbacks(touch.hold)
        removeCallbacks(touch.repeat)
        when (touch.state) {
            State.TAP -> listener.onKey(touch.key)
            State.FLICK -> listener.onText(touch.flick!!)
            State.POPUP -> listener.onText(touch.popup[touch.popupIndex])
            else -> {}
        }
        touch.state = State.DONE
    }
}
