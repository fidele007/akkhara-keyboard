package com.forcefidele.akkhara

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.media.AudioManager
import android.os.Bundle
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import androidx.customview.widget.ExploreByTouchHelper
import android.view.inputmethod.EditorInfo
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import org.json.JSONObject
import android.os.SystemClock
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min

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
    /** It holds more characters than the one in its corner (Key.holdsMoreCharacters). */
    val holdsMore = json.optBoolean("holdsMore")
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
        fun onBeginDragDelete(): Boolean = false
        fun onDragDelete(characters: Int) {}
        fun onEndDragDelete() {}
        fun onLongPress(key: KeyModel): Boolean
        /** A finished swipe that started on `start`, in this view's pixels. */
        /** `strokes` is each finger's own stroke when several fingers swiped one word one after
         *  another (empty otherwise); `path` has them cut where the next finger landed. */
        fun onSwipe(path: List<FloatArray>, start: KeyModel, taps: List<FloatArray> = emptyList(), strokes: List<List<FloatArray>> = emptyList(),
                    fingers: Int = 1, turns: Boolean = false, touches: List<List<FloatArray>> = emptyList()) {}
        /** A letter key tapped at (x, y), for the touch model. */
        fun onLetterTap(letter: String, x: Float, y: Float) {}
    }

    private val density = resources.displayMetrics.density
    private var rows: List<List<KeyModel>> = emptyList()
    var capsLocked = false
    /** The editor's IME action; picks the Enter key's icon. */
    var enterAction = EditorInfo.IME_ACTION_NONE
        set(value) { if (field != value) { field = value; invalidate() } }
    var subscriptFlicks = true

    /** The language the space bar names. */
    var spaceLabel = ""
    var swipeEnabled = false
    var colourfulTrail = false
    /** "Nintype touches": a character touch that is not Nintype's simple tap ([NinScale], engine isSimpleTap) is a stroke. */
    var nintypeTouches = false
    /** Dots on keys that hold more characters (Settings.HOLD_DOTS). */
    var holdDots = true
    /** How often each letter comes next, for KeyTargeting; null types keys as drawn. */
    var letterCounts: Map<String, Int>? = null
    /** Where the user aims at each letter key, in key pitches from its centre (TouchModel). */
    var touchShifts: Map<String, FloatArray> = emptyMap()
    /** Click on each key press (Settings.KEY_SOUND). */
    var keySound = false
    private val audio = context.getSystemService(AudioManager::class.java)
    /** The Khmer font chosen in the app; null for the system's. */
    var khmerTypeface: Typeface? = null

    private val colours = KeyColours(context)
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val border = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 1.5f * context.resources.displayMetrics.density }
    private val shadow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        setShadowLayer(3 * density, 0f, density, Color.argb(50, 0, 0, 0))
    }
    private val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private val subPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER; color = colours.subText }
    private val radius = 10 * density
    private val icons = mutableMapOf<Int, android.graphics.drawable.Drawable>()
    // Tablets (the iPad-style grid) get taller keys, as the system keyboards do.
    private val tablet get() = resources.configuration.smallestScreenWidthDp >= 600
    private val preferredRowHeight get() = (if (tablet) (if (rows.size > 4) 58 else 66) else if (rows.size > 4) 46 else 56) * density
    // System controls can reduce the height offered by the IME window. Keep
    // every row (and its hit targets) inside that space instead of clipping it.
    private val rowHeight get() = if (rows.isEmpty()) 0f else
        min(preferredRowHeight, max(0f, height - 8 * density) / rows.size)

    private enum class State { TAP, FLICK, POPUP, DRAG, DELETE_DRAG, REPEAT, SWIPE, DONE }

    private inner class Touch(val key: KeyModel, val x: Float, val y: Float) {
        var state = State.TAP
        var flick: String? = null
        var verticalPeak = 0f
        var popup: List<String> = emptyList()
        var popupIndex = 0
        var dragged = 0
        val began = android.os.SystemClock.uptimeMillis()
        /** Uptime ms when the finger lifted (0 until then). */
        var lifted = 0L
        val path = mutableListOf(floatArrayOf(x, y, 0f))
        val hold = Runnable { held(this) }
        val repeat: Runnable = object : Runnable {
            override fun run() {
                state = State.REPEAT
                click(key)
                listener.onKey(key)
                postDelayed(this, 50)
            }
        }
    }

    private val touches = mutableMapOf<Int, Touch>()

    /** Strokes of fingers that lifted while another carried the word on. */
    private val swipeSegments = mutableListOf<Touch>()

    /** A word gesture a new finger may continue (Nintype style): it has travelled a few keys, so it isn't a thumb's lift-off slide. */
    private fun joinable(touch: Touch): Boolean {
        if (touch.state != State.SWIPE) return false
        val length = touch.path.zipWithNext { a, b -> hypot(b[0] - a[0], b[1] - a[1]) }.sum()
        return length >= touch.key.rect.width()
    }

    /** A fast tap whose finger slid on lift-off is still a tap however far it slid; only a deliberate stroke lasts this long. */
    private fun heldForStroke(touch: Touch) = android.os.SystemClock.uptimeMillis() - touch.began >= MIN_STROKE_MS

    /** A finger landing while another is over a key width off its key: a word's first letters ("look") stay short of the swipe threshold, so it is a swipe the new finger carries on, not a tap that slid. */
    private fun promoteIfWordLike(touch: Touch) {
        if ((touch.state != State.TAP && touch.state != State.FLICK) || !swipeEnabled || touch.key.action != "character") return
        val last = touch.path.lastOrNull() ?: return
        val length = touch.path.zipWithNext { a, b -> hypot(b[0] - a[0], b[1] - a[1]) }.sum()
        if (touch.key.rect.contains(last[0], last[1]) || length < touch.key.rect.width() * 1.2f || !heldForStroke(touch)) return
        touch.state = State.SWIPE
        touch.flick = null
        removeCallbacks(touch.hold)
    }

    fun setGrid(grid: List<List<KeyModel>>) {
        val resized = grid.size != rows.size
        rows = grid
        if (resized) requestLayout()
        layoutKeys()
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val desiredHeight = (rows.size * preferredRowHeight + 8 * density).toInt()
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), resolveSize(desiredHeight, heightMeasureSpec))
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) = layoutKeys()

    /** Widths are percentages of the row, as on iOS; short rows are centred. */
    private fun layoutKeys() {
        if (width == 0) return
        pitchCache = 0f to emptyList()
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
        explorer.invalidateRoot() // TalkBack reads the new keys, not the ones it knew
    }

    private fun keyAt(x: Float, y: Float): KeyModel? {
        if (rows.isEmpty() || rowHeight <= 0) return null
        val row = rows.getOrNull(((y - 4 * density) / rowHeight).toInt().coerceIn(0, rows.size - 1)) ?: return null
        val nearest = row.minByOrNull { if (x < it.rect.left) it.rect.left - x else if (x > it.rect.right) x - it.rect.right else 0f }
        return if (nearest != null && letterOf(nearest) != null) targeted(x, y) ?: nearest else nearest
    }

    /** The lowercase letter `key` types, if it types a single letter. */
    fun letterOf(key: KeyModel): String? {
        if (key.action != "character") return null
        val text = key.text?.lowercase() ?: return null
        // Letters and marks, as CharacterSet.letters reads them: Khmer vowel signs count.
        return text.takeIf { it.codePointCount(0, it.length) == 1 && Character.getType(it.codePointAt(0)).toByte() in LETTERS }
    }

    private var pitchCache = 0f to emptyList<List<KeyModel>>()

    /** The median distance between neighbouring letter keys (SwipeDecoder.pitch). */
    fun pitch(): Float {
        if (pitchCache.second === rows && pitchCache.first > 0) return pitchCache.first
        val centres = rows.flatten().filter { letterOf(it) != null }.map { floatArrayOf(it.rect.centerX(), it.rect.centerY()) }
        val nearest = centres.map { a -> centres.filter { it !== a }.minOfOrNull { hypot(a[0] - it[0], a[1] - it[1]) } ?: 1f }.sorted()
        pitchCache = (nearest.getOrNull(nearest.size / 2) ?: 1f) to rows
        return pitchCache.first
    }

    /** The space bar's bounds, in this view's coordinates. */
    fun spaceRect(): RectF? = rows.flatten().firstOrNull { it.action == "space" }?.rect

    /**
     * Every key's centre, row by row, as the engine's grid lists them (for swipes),
     * each letter key moved [aim] of the way to where the user's taps land (KeyboardView.swift's
     * characterKeyCentres: swipes use half).
     */
    fun keyCentres(aim: Float = 0f): List<FloatArray> {
        val pitch = pitch()
        return rows.flatten().map { key ->
            val shift = if (aim > 0f) letterOf(key)?.let { touchShifts[it] } else null
            floatArrayOf(key.rect.centerX() + (shift?.get(0) ?: 0f) * pitch * aim, key.rect.centerY() + (shift?.get(1) ?: 0f) * pitch * aim)
        }
    }

    /** Each letter key's centre: where the user aims at it, or as drawn. */
    fun letterCentres(drawn: Boolean = false): Map<String, FloatArray> {
        val pitch = pitch()
        return rows.flatten().mapNotNull { key ->
            letterOf(key)?.let { letter ->
                val shift = if (drawn) null else touchShifts[letter]
                letter to floatArrayOf(key.rect.centerX() + (shift?.get(0) ?: 0f) * pitch, key.rect.centerY() + (shift?.get(1) ?: 0f) * pitch)
            }
        }.toMap()
    }

    /**
     * KeyTargeting: near the edge between letters, the one the word more
     * likely continues with, among the letters within reach, each read where
     * the user aims at it. Null without odds or a learned aim.
     */
    private fun targeted(x: Float, y: Float): KeyModel? {
        val counts = letterCounts
        val letters = rows.flatten().mapNotNull { key -> letterOf(key)?.let { it to key } }
        if (counts.isNullOrEmpty() && letters.none { touchShifts.containsKey(it.first) }) return null
        val pitch = pitch()
        val sigma = TAP_SPREAD * pitch
        val reach = REACH * pitch
        val total = counts?.values?.sum() ?: 0
        var best: KeyModel? = null
        var bestScore = Double.NEGATIVE_INFINITY
        for ((letter, key) in letters) {
            val shift = touchShifts[letter]
            val left = key.rect.left + (shift?.get(0) ?: 0f) * pitch
            val top = key.rect.top + (shift?.get(1) ?: 0f) * pitch
            if (x < left - reach || x > left + key.rect.width() + reach || y < top - reach || y > top + key.rect.height() + reach) continue
            // A key is as likely as what it types tapped and flicked.
            val n = (counts?.get(letter) ?: 0) + (key.sub?.let { counts?.get(it) } ?: 0)
            val odds = if (total > 0) max(n.toDouble() / total, 0.005) else 1.0
            val dx = (x - left - key.rect.width() / 2).toDouble()
            val dy = (y - top - key.rect.height() / 2).toDouble()
            val score = ln(odds) - (dx * dx + dy * dy) / (2.0 * sigma * sigma)
            if (score > bestScore) { bestScore = score; best = key }
        }
        return best
    }

    private fun icon(key: KeyModel): Int? = when (key.icon) {
        "delete.left" -> R.drawable.ic_backspace
        "shift" -> R.drawable.ic_shift
        "shift.fill" -> if (capsLocked) R.drawable.ic_shift_lock_filled else R.drawable.ic_shift_filled
        "arrow.left.arrow.right" -> R.drawable.ic_language_switch
        "return" -> when (enterAction) {
            EditorInfo.IME_ACTION_SEARCH -> R.drawable.ic_search
            EditorInfo.IME_ACTION_DONE -> R.drawable.ic_check
            EditorInfo.IME_ACTION_GO, EditorInfo.IME_ACTION_NEXT, EditorInfo.IME_ACTION_SEND -> R.drawable.ic_keyboard_double_arrow_right
            else -> R.drawable.ic_keyboard_return
        }
        "akkhara.grinning.face" -> R.drawable.ic_mood
        "keyboard.chevron.compact.down" -> R.drawable.ic_expand_more
        "rectangle.split.2x1" -> R.drawable.ic_split
        else -> null
    }

    override fun onDraw(canvas: Canvas) {
        // Not drawColor: the parents don't clip children, so it would paint over the bar above.
        fill.color = colours.plate
        canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), fill)
        if (rowHeight <= 0) return
        val pressed = touches.values.map { it.key }.toSet()
        // Gboard's tablet keys stand further apart (~10dp across, ~13dp down).
        val inset = (if (tablet) 5f else 2.5f) * density
        val vInset = (if (tablet) 6.5f else 4f) * density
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
            // Only the action key is a pill; pressed keys keep their shape and change colour.
            val corner = if (enter) r.height() / 2 else radius
            fill.color = background
            if (!key.special && !down) canvas.drawRoundRect(r, corner, corner, shadow.apply { color = background })
            canvas.drawRoundRect(r, corner, corner, fill)
            if (colours.keyBorder != 0 && !down) canvas.drawRoundRect(r, corner, corner, border.apply { color = colours.keyBorder })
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
                key.icon == "space" -> ""
                else -> key.label
            }
            labelPaint.color = if (space) colours.subText else foreground
            labelPaint.typeface = if (khmerTypeface != null && text.any { it in '\u1780'..'\u17FF' }) khmerTypeface else Typeface.DEFAULT
            labelPaint.textSize = when {
                space -> 14f
                key.special -> 16f
                // Shared layouts enlarge Latin letters for iOS. Android uses
                // a smaller base while retaining reductions for compact labels.
                else -> 20f * key.fontScale.coerceIn(0.6f, 1f)
            } * density // Keep labels proportional to the fixed-size key geometry.
            // Long labels (១២៣ in the Khmer font) shrink to fit their key.
            val room = r.width() - 8 * density
            val wide = labelPaint.measureText(text)
            if (wide > room) labelPaint.textSize *= room / wide
            val baseline = r.centerY() - (labelPaint.descent() + labelPaint.ascent()) / 2
            canvas.drawText(text, r.centerX(), baseline, labelPaint)
            key.sub?.let {
                subPaint.textSize = 11 * density
                canvas.drawText(it, r.right - 9 * density, r.top + 13 * density, subPaint)
            }
            if (holdDots && key.holdsMore) {
                fill.color = colours.subText
                canvas.drawCircle(r.left + 7 * density, r.bottom - 7 * density, 2 * density, fill)
            }
        }
        for (touch in touches.values) {
            if (touch.state == State.SWIPE) {
                drawTrail(canvas, touch.path, touch.began)
                drawSwipePreview(canvas, touch.path)
            } else drawBubble(canvas, touch)
        }
        if (fading.isNotEmpty()) {
            val now = SystemClock.uptimeMillis()
            fading = fading.filter { (path, began) -> now - began - (path.last()[2] * 1000).toLong() < TRAIL_LIFE_MS }
            fading.forEach { (path, began) -> drawTrail(canvas, path, began) }
            if (fading.isNotEmpty()) postInvalidateOnAnimation()
        }
    }

    /** The swipe's trail: full width at the fingertip, thinning toward where it began. */
    private fun drawTrail(canvas: Canvas, path: List<FloatArray>, began: Long) {
        if (colourfulTrail && path.size > 1) return drawRibbon(canvas, path, began)
        trail.color = colours.accent
        for (i in 1 until path.size) {
            trail.strokeWidth = 7 * density * (0.25f + 0.75f * i / path.size)
            canvas.drawLine(path[i - 1][0], path[i - 1][1], path[i][0], path[i][1], trail)
        }
        trail.alpha = 200
    }

    /**
     * The colourful trail: one opaque ribbon through a Catmull-Rom curve of the touch samples, thick at
     * the fingertip and thinning to nothing with age (so no alpha, and no beads where the round caps
     * overlap), over two soft halos that are each composited once. Colours drift toward the head.
     */
    private fun drawRibbon(canvas: Canvas, path: List<FloatArray>, began: Long) {
        val now = SystemClock.uptimeMillis()
        val dist = FloatArray(path.size)
        for (i in 1 until path.size) dist[i] = dist[i - 1] + hypot(path[i][0] - path[i - 1][0], path[i][1] - path[i - 1][1])
        fun life(i: Int) = (1 - (now - began - (path[i][2] * 1000).toLong()).toFloat() / TRAIL_LIFE_MS).coerceIn(0f, 1f)
        val s = ArrayList<FloatArray>() // x, y, life, distance
        for (i in 1 until path.size) {
            val p0 = path[maxOf(i - 2, 0)]; val p1 = path[i - 1]; val p2 = path[i]; val p3 = path[minOf(i + 1, path.size - 1)]
            val steps = (hypot(p2[0] - p1[0], p2[1] - p1[1]) / (3 * density)).toInt().coerceIn(1, 8)
            for (k in 0 until steps) {
                val t = k / steps.toFloat()
                fun axis(a: Float, b: Float, c: Float, d: Float) =
                    0.5f * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t * t * t)
                s.add(floatArrayOf(axis(p0[0], p1[0], p2[0], p3[0]), axis(p0[1], p1[1], p2[1], p3[1]),
                    life(i - 1) + (life(i) - life(i - 1)) * t, dist[i - 1] + (dist[i] - dist[i - 1]) * t))
            }
        }
        s.add(floatArrayOf(path.last()[0], path.last()[1], life(path.size - 1), dist.last()))
        val phase = now * 0.04f * density
        for ((extra, alpha) in listOf(14f to 26, 7f to 46, 0f to 255)) {
            if (alpha < 255) canvas.saveLayerAlpha(null, alpha)
            for (i in 1 until s.size) {
                if (s[i][2] <= 0.01f) continue
                trail.strokeWidth = (extra + 10 * s[i][2]) * density
                trail.color = blendTrail((s[i][3] + phase) / (56 * density))
                canvas.drawLine(s[i - 1][0], s[i - 1][1], s[i][0], s[i][1], trail)
            }
            if (alpha < 255) canvas.restore()
        }
        val head = s.last()
        if (head[2] > 0.9f) {
            glow.color = blendTrail((head[3] + phase) / (56 * density))
            glow.alpha = 90
            canvas.drawCircle(head[0], head[1], 12 * density, glow)
        }
        trail.alpha = 200
        if (head[2] > 0f) postInvalidateOnAnimation() // keeps the colours drifting while the finger rests
    }

    private val glow = Paint(Paint.ANTI_ALIAS_FLAG)

    /** The trail colour `f` palette steps along, blended between neighbouring colours. */
    private fun blendTrail(f: Float): Int {
        val i = f.toInt() % TRAIL_COLOURS.size
        return androidx.core.graphics.ColorUtils.blendARGB(TRAIL_COLOURS[i], TRAIL_COLOURS[(i + 1) % TRAIL_COLOURS.size], f - f.toInt())
    }

    /** The letter under the fingertip, popped up above it like a tapped key's bubble, so it can be read mid-swipe. */
    private fun drawSwipePreview(canvas: Canvas, path: List<FloatArray>) {
        val last = path.lastOrNull() ?: return
        val key = keyAt(last[0], last[1]) ?: return
        if (key.special || key.action != "character") return
        val text = key.text ?: return
        val bottom = key.rect.top + 4 * density
        val box = RectF(key.rect.left, bottom - rowHeight * 1.1f, key.rect.right, bottom)
        fill.color = colours.popup
        shadow.color = colours.popup
        canvas.drawRoundRect(box, radius * 1.6f, radius * 1.6f, shadow)
        canvas.drawRoundRect(box, radius * 1.6f, radius * 1.6f, fill)
        labelPaint.color = colours.text
        labelPaint.textSize = 26 * density
        canvas.drawText(text, box.centerX(), box.centerY() - (labelPaint.descent() + labelPaint.ascent()) / 2, labelPaint)
    }

    /** The lifted colourful trails, left to fade, one per finger: its points and when its touch began. */
    private var fading: List<Pair<List<FloatArray>, Long>> = emptyList()
    private val trail = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; alpha = 200 }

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
            labelPaint.textSize = 26 * density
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
                // Rollover: a new finger lands the taps still held, and ends
                // any swipe (a thumb sliding as the other types).
                // Fingers landing together are one two-thumb swipe (they take turns), not rollover.
                val now = android.os.SystemClock.uptimeMillis()
                val together = { t: Touch -> now - t.began <= PAIR_WINDOW_MS }
                touches.values.forEach(::promoteIfWordLike)
                val joining = touches.values.any { joinable(it) || (it.state == State.SWIPE && together(it)) }
                if (!joining) {
                    for (other in touches.values) {
                        if (together(other)) continue
                        if (other.state == State.TAP) finish(other) else if (other.state == State.SWIPE) other.state = State.DONE
                    }
                    swipeSegments.clear()
                    fading = emptyList() // a new swipe wipes the fading ones
                }
                val i = event.actionIndex
                val key = keyAt(event.getX(i), event.getY(i)) ?: return true
                val touch = Touch(key, event.getX(i), event.getY(i))
                touches[event.getPointerId(i)] = touch
                if (joining) {
                    touch.state = State.SWIPE
                    invalidate()
                    return true
                }
                performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                click(key)
                if (key.repeats) {
                    postDelayed(touch.repeat, 400)
                } else {
                    postDelayed(touch.hold, 350)
                }
                invalidate()
            }
            MotionEvent.ACTION_MOVE -> for (i in 0 until event.pointerCount) {
                val touch = touches[event.getPointerId(i)] ?: continue
                for (h in 0 until event.historySize) {
                    moved(touch, event.getHistoricalX(i, h) - touch.x,
                        event.getHistoricalY(i, h) - touch.y, event.getHistoricalX(i, h))
                }
                moved(touch, event.getX(i) - touch.x, event.getY(i) - touch.y, event.getX(i))
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> {
                touches.remove(event.getPointerId(event.actionIndex))?.let { it.lifted = event.eventTime; finish(it) }
                invalidate()
            }
            MotionEvent.ACTION_CANCEL -> cancelTouches()
        }
        return true
    }

    private fun click(key: KeyModel) {
        // -1: the system's own key volume, silent with the ringer.
        if (keySound) audio?.playSoundEffect(when (key.action) {
            "backspace" -> AudioManager.FX_KEYPRESS_DELETE
            "space" -> AudioManager.FX_KEYPRESS_SPACEBAR
            "enter" -> AudioManager.FX_KEYPRESS_RETURN
            else -> AudioManager.FX_KEYPRESS_STANDARD
        }, -1f)
    }

    /** What TalkBack calls `key`: its label, or for an icon key what it does (iOS: KeyButton.accessibilityName). */
    internal fun spokenName(key: KeyModel): String = when (key.action) {
        "backspace" -> t("Delete")
        "shift", "unshift" -> t("Shift")
        "space" -> t("Space")
        "enter" -> t("Return")
        "emoji" -> t("Emoji")
        "modeChange" -> t("Next Layout")
        "dismissKeyboard" -> t("Hide keyboard")
        "toggleSplit" -> t("Split keyboard")
        else -> key.label.ifEmpty { key.text ?: key.action }
    }

    /** The keys are drawn, not views: this gives TalkBack each one to find, read and press. */
    private val explorer = object : ExploreByTouchHelper(this) {
        private val keys get() = rows.flatten()

        override fun getVirtualViewAt(x: Float, y: Float) = keys.indexOf(keyAt(x, y)).takeIf { it >= 0 } ?: INVALID_ID
        override fun getVisibleVirtualViews(ids: MutableList<Int>) { ids += keys.indices }

        override fun onPopulateNodeForVirtualView(id: Int, node: AccessibilityNodeInfoCompat) {
            val key = keys.getOrNull(id)
            node.contentDescription = key?.let(::spokenName).orEmpty()
            node.className = android.widget.Button::class.java.name
            node.isTextEntryKey = true
            node.addAction(AccessibilityNodeInfoCompat.ACTION_CLICK)
            // A node must have a size, even one asked for just after its key went away.
            @Suppress("DEPRECATION")
            node.setBoundsInParent(android.graphics.Rect().also { key?.rect?.roundOut(it); if (it.isEmpty) it.set(0, 0, 1, 1) })
        }

        override fun onPerformActionForVirtualView(id: Int, action: Int, arguments: Bundle?): Boolean {
            val key = keys.getOrNull(id) ?: return false
            if (action != AccessibilityNodeInfoCompat.ACTION_CLICK) return false
            click(key)
            listener.onKey(key)
            return true
        }
    }

    init { ViewCompat.setAccessibilityDelegate(this, explorer) }

    override fun dispatchHoverEvent(event: MotionEvent) = explorer.dispatchHoverEvent(event) || super.dispatchHoverEvent(event)

    private fun cancelTouches() {
        touches.values.forEach {
            removeCallbacks(it.hold); removeCallbacks(it.repeat)
            if (it.state == State.DELETE_DRAG) listener.onEndDragDelete()
        }
        touches.clear()
        swipeSegments.clear()
        invalidate()
    }

    /** A keyboard hidden mid-touch gets no ACTION_CANCEL, which left the popup stuck on return. */
    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility != VISIBLE) cancelTouches()
    }

    override fun onDetachedFromWindow() {
        cancelTouches()
        super.onDetachedFromWindow()
    }

    private fun moved(touch: Touch, dx: Float, dy: Float, x: Float) {
        val key = touch.key
        if (key.action == "backspace" && touch.state in listOf(State.TAP, State.REPEAT, State.DELETE_DRAG)) {
            val count = max(0, (-dx / (12 * density)).toInt())
            if (touch.state != State.DELETE_DRAG && count > 0 && listener.onBeginDragDelete()) {
                touch.state = State.DELETE_DRAG
                removeCallbacks(touch.hold)
                removeCallbacks(touch.repeat)
            }
            if (touch.state == State.DELETE_DRAG && count != touch.dragged) {
                listener.onDragDelete(count)
                touch.dragged = count
                performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            }
            return
        }
        when (touch.state) {
            State.POPUP -> {
                val index = ((x - popupLeft(touch)) / key.rect.width()).toInt().coerceIn(0, touch.popup.size - 1)
                if (index != touch.popupIndex) { touch.popupIndex = index; invalidate() }
            }
            State.SWIPE -> {
                touch.path += floatArrayOf(x, touch.y + dy, (android.os.SystemClock.uptimeMillis() - touch.began) / 1000f)
                invalidate()
            }
            State.TAP, State.FLICK -> {
                touch.path += floatArrayOf(x, touch.y + dy, (android.os.SystemClock.uptimeMillis() - touch.began) / 1000f)
                if (abs(dy) > abs(touch.verticalPeak)) touch.verticalPeak = dy
                if (swipeEnabled && key.action == "character" && promotesToSwipe(key, touch.x + dx, touch.y + dy, dx, dy, touch.verticalPeak)) {
                    touch.state = State.SWIPE
                    touch.flick = null
                    removeCallbacks(touch.hold)
                    invalidate()
                } else if (key.action == "space" && abs(dx) > 16 * density && abs(dx) > abs(dy)) {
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

    /**
     * KeyboardModels.shouldPromoteToSwipe: out of the key and two key widths
     * away; a key with a flick stays a flick while the drag is mostly vertical
     * and within three rows, unless it turns back by half a row.
     */
    private fun promotesToSwipe(key: KeyModel, px: Float, py: Float, dx: Float, dy: Float, verticalPeak: Float): Boolean {
        val r = key.rect
        // Up a key height with a letter above is a swipe to it (ដ to េ), not a flick.
        if (-dy >= r.height() && letterCentres(drawn = true).values.any { it[1] < r.top }) return true
        if (r.contains(px, py) || max(hypot(dx, dy), abs(verticalPeak)) < min(r.width(), r.height()) * 2) return false
        val flicks = key.flickText(downward = true, subscripts = subscriptFlicks) != null ||
            key.flickText(downward = false, subscripts = subscriptFlicks) != null
        // មិន goes up to ិ then back down to ន, staying within three rows.
        val turned = abs(verticalPeak) >= min(r.width(), r.height()) * 2 &&
            (if (verticalPeak > 0) verticalPeak - dy else dy - verticalPeak) >= r.height() * 0.5f
        return turned || !flicks || abs(dx) >= abs(dy) || abs(dy) > r.height() * 3
    }

    /** Mootouch::isSimpleTap on this touch, its lift included (NintypeDecoder.isSimpleTap). */
    private fun isSimpleTap(touch: Touch): Boolean {
        val lifted = ((if (touch.lifted > 0) touch.lifted else android.os.SystemClock.uptimeMillis()) - touch.began) / 1000.0
        val pts = touch.path.map { org.json.JSONArray(listOf(it[0].toDouble(), it[1].toDouble(), it[2].toDouble())) } +
            org.json.JSONArray(listOf(touch.path.last()[0].toDouble(), touch.path.last()[1].toDouble(), lifted))
        val centres = letterCentres(drawn = true).values.map { org.json.JSONArray(listOf(it[0].toDouble(), it[1].toDouble())) }
        val (density, uiScale) = NinScale.of(resources.displayMetrics)
        return Engine.call("isSimpleTap", "points" to org.json.JSONArray(pts), "centres" to org.json.JSONArray(centres),
            "density" to density, "uiScale" to uiScale).optBoolean("tap", true)
    }

    private fun finish(touch: Touch) {
        removeCallbacks(touch.hold)
        removeCallbacks(touch.repeat)
        // Nintype decides tap or stroke when the finger lifts (a tap ends close to where it began), not
        // mid-touch at a set distance: a touch that ended this far from its start is a stroke however short
        // ("look" never gets two keys from the "l"). One that decodes to nothing types its first key.
        if (touch.state == State.TAP && swipeEnabled && touch.key.action == "character" && touch.path.size > 1) {
            val last = touch.path.last()
            val stroke = if (nintypeTouches) !isSimpleTap(touch)
                else hypot(last[0] - touch.path[0][0], last[1] - touch.path[0][1]) >= touch.key.rect.width() * STROKE_RELEASE_FACTOR && heldForStroke(touch)
            if (stroke) touch.state = State.SWIPE
        }
        when (touch.state) {
            State.DELETE_DRAG -> listener.onEndDragDelete()
            State.SWIPE -> {
                // Another finger still swiping: the word isn't over until it lifts too.
                if (touches.values.any { it.state == State.SWIPE }) {
                    swipeSegments += touch
                } else {
                    // A finger that only tapped names a letter; it doesn't steer.
                    val (strokes, tapped) = (swipeSegments + touch).partition {
                        it.path.zipWithNext { a, b -> hypot(b[0] - a[0], b[1] - a[1]) }.sum() >= it.key.rect.width() / 2
                    }
                    val all = strokes.ifEmpty { listOf(touch) }.sortedBy { it.began }
                    swipeSegments.clear()
                    if (colourfulTrail) { fading = all.filter { it.path.isNotEmpty() }.map { it.path to it.began }; invalidate() }
                    val origin = all[0].began
                    val turns = all.size > 1 && all.all { it.began - origin <= PAIR_WINDOW_MS }
                    // Fingers down together take turns: samples interleave by time. Otherwise the
                    // newest finger down steers: each stroke runs only until the next lands.
                    val path = (if (turns) all.flatMap { t -> t.path.map { floatArrayOf(it[0], it[1], (t.began - origin) / 1000f + it[2]) } }.sortedBy { it[2] }
                    else all.flatMapIndexed { n, t ->
                        val cutoff = all.getOrNull(n + 1)?.began ?: Long.MAX_VALUE
                        t.path.filter { t.began + (it[2] * 1000).toLong() < cutoff }
                            .map { floatArrayOf(it[0], it[1], (t.began - origin) / 1000f + it[2]) }
                    }).toMutableList()
                    // Fingers one after another keep a stroke each, for the decoder to split the word between.
                    val perFinger = (if (turns || all.size < 2) emptyList() else all.map { t ->
                        t.path.map { floatArrayOf(it[0], it[1], (t.began - origin) / 1000f + it[2]) }.toMutableList()
                    }).toMutableList()
                    // A finger that landed after every stroke ended carries the word on to its key; earlier ones force a letter.
                    val end = all.maxOf { it.began + ((it.path.lastOrNull()?.get(2) ?: 0f) * 1000).toLong() }
                    val (late, early) = (if (strokes.isEmpty()) emptyList() else tapped).partition { it.began >= end - 150 }
                    late.forEach { t ->
                        val at = (t.began - origin) / 1000f
                        while (path.lastOrNull()?.let { it[2] >= at } == true) path.removeAt(path.lastIndex)
                        path += floatArrayOf(t.x, t.y, at)
                        // The decoder takes it as the word's last letter (SwipeDecoder.scoredStrokes).
                        if (!turns) {
                            if (perFinger.isEmpty()) all.forEach { f -> perFinger += f.path.map { floatArrayOf(it[0], it[1], (f.began - origin) / 1000f + it[2]) }.toMutableList() }
                            perFinger += mutableListOf(floatArrayOf(t.x, t.y, at))
                        }
                    }
                    val taps = early.map { floatArrayOf(it.x, it.y, (it.began - origin) / 1000f) }
                    // The lift itself, so a pause before it counts.
                    path.lastOrNull()?.let { last -> path += floatArrayOf(last[0], last[1], (android.os.SystemClock.uptimeMillis() - origin) / 1000f) }
                    // Every touch as it was, for the Nintype-style engine: strokes, then taps, nothing cut or merged,
                    // each with its lift so the engine sees how long the finger rested (the samples stop at its last move).
                    fun asTouch(t: Touch): List<FloatArray> {
                        val pts = t.path.map { floatArrayOf(it[0], it[1], (t.began - origin) / 1000f + it[2]) }
                        val lifted = ((t.lifted.takeIf { it > 0 } ?: t.began) - origin) / 1000f
                        return if (lifted > pts.last()[2]) pts + floatArrayOf(pts.last()[0], pts.last()[1], lifted) else pts
                    }
                    val touchStrokes = all.map(::asTouch) + (if (strokes.isEmpty()) emptyList() else tapped).map(::asTouch)
                    listener.onSwipe(path, all[0].key, taps, perFinger, all.size + tapped.size, turns, touchStrokes)
                }
            }
            State.TAP -> {
                letterOf(touch.key)?.let { listener.onLetterTap(it, touch.x, touch.y) }
                listener.onKey(touch.key)
            }
            State.FLICK -> listener.onText(touch.flick!!)
            State.POPUP -> listener.onText(touch.popup[touch.popupIndex])
            else -> {}
        }
        touch.state = State.DONE
    }

    companion object {
        private const val TRAIL_LIFE_MS = 1500L
        /** KeyButton.strokeReleaseFactor: a touch ending this many key widths from where it began is a stroke. */
        private const val STROKE_RELEASE_FACTOR = 0.8f
        private const val MIN_STROKE_MS = 120L
        /** Fingers landing within this of each other are one two-thumb swipe, not rollover typing. */
        private const val PAIR_WINDOW_MS = 150L
        /** The colourful swipe trail's colours, one per stretch of travel. */
        private val TRAIL_COLOURS = intArrayOf(0xFF2196F3.toInt(), 0xFFF44336.toInt(), 0xFF4CAF50.toInt(), 0xFFFFC107.toInt(), 0xFFFF9800.toInt())
        /** LatinRanker.tapSpread: how far taps scatter around a key's centre, in pitches. */
        const val TAP_SPREAD = 0.3f
        /** KeyTargeting.reach: how far past its edge a letter can claim a tap, in pitches. */
        const val REACH = 0.3f
        private val LETTERS = setOf(Character.UPPERCASE_LETTER, Character.LOWERCASE_LETTER, Character.TITLECASE_LETTER,
            Character.MODIFIER_LETTER, Character.OTHER_LETTER, Character.NON_SPACING_MARK, Character.COMBINING_SPACING_MARK,
            Character.ENCLOSING_MARK)
    }
}
