package com.forcefidele.akkhara

import android.graphics.Paint
import android.graphics.Typeface
import android.provider.Settings.Global
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONArray
import kotlin.math.max

/** The tips, each with a looping demo on the real key layouts (iOS: TipDemo). */
enum class Tip(val text: String, val icon: Int) {
    SWITCH_LANGUAGE("Tap ⇄ to switch between Khmer and English.", R.drawable.ic_swap_horiz),
    LONG_PRESS("Hold a key for more characters.", R.drawable.ic_touch_app),
    SPACE_SLIDE("Slide along the space bar to move the cursor.", R.drawable.ic_space_bar),
    FLICK("Flick up for a subscript.", R.drawable.ic_arrow_upward),
    FLICK_DOWN("Flick down for the shifted character.", R.drawable.ic_arrow_downward),
    DIACRITIC("Hold ់ for a matching mark, such as ៏ after ក.", R.drawable.ic_touch_app),
    DOUBLE_VOWEL("Type a vowel twice: ា ា → ាំ, ុ ុ → ុះ.", R.drawable.ic_repeat),
    KHNHOM("Type ញ then ំ for ខ្ញុំ.", R.drawable.ic_keyboard_double_arrow_right),
    DOUBLE_STOP("Type ។ twice for ៕.", R.drawable.ic_repeat),
    ROMAN("Type Latin letters for Khmer suggestions.", R.drawable.ic_translate),
    SWIPE("Swipe to type a word. Tap a suggestion to correct it.", R.drawable.ic_touch_app),
    LOGO("Tap the Akkhara logo for quick settings.", R.drawable.ic_settings),
    EMOJI_SEARCH("Tap Search in the emoji panel to find an emoji.", R.drawable.ic_search),
    TEACH("Tap + to type the Khmer for a roman word the bar doesn't know. It remembers it.", R.drawable.ic_add),
    PASTE("After you copy text, tap Paste.", R.drawable.ic_content_paste),
    HIDE_KEYBOARD("Swipe down on the logo to hide the keyboard.", R.drawable.ic_keyboard),
    KHMERISM_STOP("ំ and ់ sit beside the space bar. Flick ំ down to type ។.", R.drawable.ic_arrow_downward),
    KHMERISM_DIGIT("Flick a top-row letter down to type its digit, such as ១ on ហ.", R.drawable.ic_arrow_downward),
    KHMERISM_DIACRITIC("Hold ៉ to get the mark that suits the letter before it, such as ៏ after ក.", R.drawable.ic_touch_app);

    /** The three tips written for the Khmerism layout, which they draw whatever layout is in use (iOS: TipDemo.layout). */
    val isKhmerism get() = this == KHMERISM_STOP || this == KHMERISM_DIGIT || this == KHMERISM_DIACRITIC
}

/** A tip, collapsed by default: a long list of looping demos is hard to scan. */
@Composable
fun TipRow(tip: Tip, shape: Shape) = Cell(shape) {
    var open by rememberSaveable(tip) { mutableStateOf(false) }
    val turn by animateFloatAsState(if (open) 180f else 0f, label = "chevron")
    Column {
        ListItem(
            headlineContent = { Text(t(tip.text)) },
            leadingContent = { Icon(painterResource(tip.icon), null, tint = MaterialTheme.colorScheme.primary) },
            trailingContent = { Icon(painterResource(R.drawable.ic_expand_more), null, Modifier.rotate(turn)) },
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            modifier = Modifier.clickable { open = !open },
        )
        AnimatedVisibility(open) { Box(Modifier.padding(start = 12.dp, end = 12.dp, bottom = 12.dp)) { TipDemo(tip) } }
    }
}

/** 0..1 through a loop of `period` ms, driven by the frame clock. Animations off shows the completed result. */
@Composable
fun clock(period: Int): Float {
    val context = LocalContext.current
    val still = remember { Global.getFloat(context.contentResolver, Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
    val p by produceState(if (still) 0.9f else 0f, period, still) {
        var start: Long? = null
        if (!still) while (true) withFrameMillis {
            val origin = start ?: it.also { start = it }
            value = ((it - origin) % period) / period.toFloat()
        }
    }
    return p
}

fun engineGrid(language: String, page: String, before: String = "", layout: String? = null): List<List<KeyModel>> =
    Engine.call("grid", "language" to language, "page" to page, "before" to before, "word" to layout).optJSONArray("list")?.let(::gridOf).orEmpty()

/** The engine's key grid JSON (rows of Key.json) as keys. */
fun gridOf(rows: JSONArray): List<List<KeyModel>> =
    List(rows.length()) { r -> rows.getJSONArray(r).let { row -> List(row.length()) { KeyModel(row.getJSONObject(it)) } } }

private fun List<List<KeyModel>>.char(c: String) = flatten().firstOrNull { it.action == "character" && it.text == c }

@Composable
fun TipDemo(tip: Tip) {
    val p = clock(3000)
    fun seg(a: Float, b: Float) = ((p - a) / (b - a)).coerceIn(0f, 1f)
    fun within(a: Float, b: Float) = p >= a && p < b
    val language = when (tip) {
        Tip.SWITCH_LANGUAGE -> if (p < 0.45f) "khmer" else "english"
        Tip.TEACH -> if (p < 0.4f) "english" else "khmer"
        Tip.SPACE_SLIDE, Tip.ROMAN, Tip.LOGO, Tip.EMOJI_SEARCH, Tip.PASTE, Tip.HIDE_KEYBOARD -> "english"
        else -> "khmer"
    }
    val page = if (tip == Tip.KHNHOM) "shift" else "normal"
    val markTip = tip == Tip.DIACRITIC || tip == Tip.KHMERISM_DIACRITIC
    val before = if (markTip && p >= 0.15f) "ក" else ""
    val layout = if (tip.isKhmerism) "Khmerism" else null
    val grid = remember(language, page, before, layout) { engineGrid(language, page, before, layout) }
    val adaptedMark = remember(tip) {
        if (markTip) engineGrid("khmer", "normal", "ក", layout).flatten().firstOrNull { "៏" in it.held } else null
    }

    val pressed: (KeyModel) -> Boolean = when (tip) {
        Tip.SWITCH_LANGUAGE -> { key -> within(0.3f, 0.45f) && key.action == "modeChange" }
        Tip.LONG_PRESS -> { key -> within(0.1f, 0.8f) && key.text == "ផ" }
        Tip.SPACE_SLIDE -> { key -> within(0.1f, 0.9f) && key.action == "space" }
        Tip.FLICK -> { key -> within(0.2f, 0.7f) && key.text == "រ" }
        Tip.FLICK_DOWN -> { key -> within(0.2f, 0.7f) && key.text == "ក" }
        Tip.KHMERISM_STOP -> { key -> within(0.2f, 0.7f) && key.text == "ំ" }
        Tip.KHMERISM_DIGIT -> { key -> within(0.2f, 0.7f) && key.text == "ហ" }
        Tip.DIACRITIC, Tip.KHMERISM_DIACRITIC -> { key -> (within(0.05f, 0.15f) && key.text == "ក") || (within(0.3f, 0.8f) && adaptedMark != null && key.text == adaptedMark.text) }
        Tip.DOUBLE_VOWEL -> { key -> (within(0.05f, 0.15f) && key.text == "ក") || ((within(0.3f, 0.4f) || within(0.5f, 0.6f)) && key.text == "ា") }
        Tip.KHNHOM -> { key -> (within(0.15f, 0.3f) && key.text == "ញ") || (within(0.45f, 0.6f) && key.text == "ំ") }
        Tip.DOUBLE_STOP -> { key -> (within(0.15f, 0.25f) || within(0.35f, 0.45f)) && key.text == "។" }
        Tip.SWIPE, Tip.LOGO, Tip.TEACH, Tip.PASTE, Tip.HIDE_KEYBOARD -> { _ -> false }
        Tip.EMOJI_SEARCH -> {
            val t = 3 * seg(0.1f, 0.5f)
            val letter = "cat"[minOf(t.toInt(), 2)].toString();
            { key -> within(0.1f, 0.5f) && t - t.toInt() < 0.7f && key.text == letter }
        }
        Tip.ROMAN -> {
            val t = 5 * seg(0.05f, 0.45f)
            val letter = "sneha"[minOf(t.toInt(), 4)].toString();
            { key -> (within(0.05f, 0.45f) && t - t.toInt() < 0.7f && key.text == letter) || (within(0.5f, 0.6f) && key.action == "space") }
        }
    }
    val finger = when (tip) {
        Tip.SPACE_SLIDE -> Offset(-50 * seg(0.25f, 0.8f), 0f)
        Tip.FLICK -> Offset(0f, -26 * seg(0.3f, 0.55f))
        Tip.FLICK_DOWN, Tip.KHMERISM_STOP, Tip.KHMERISM_DIGIT -> Offset(0f, 26 * seg(0.3f, 0.55f))
        else -> Offset.Zero
    }

    Column(
        Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(16.dp)).padding(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(Modifier.fillMaxWidth().height(40.dp), contentAlignment = Alignment.Center) {
            when (tip) {
                Tip.SWITCH_LANGUAGE -> Line(if (p < 0.45f) "ខ្មែរ" else "English")
                Tip.LONG_PRESS -> {
                    val items = grid.char("ផ")?.held.orEmpty()
                    val target = items.indexOf("ៀ").coerceAtLeast(0)
                    Line(if (p >= 0.8f) items.getOrElse(target) { "" } else "")
                }
                Tip.SPACE_SLIDE -> {
                    val n = (11 - 6 * seg(0.25f, 0.8f)).toInt()
                    Line("Hello world".let { it.take(n) + "|" + it.drop(n) })
                }
                Tip.FLICK -> Line(if (p > 0.65f) "្រ" else "")
                Tip.FLICK_DOWN -> Line(if (p > 0.65f) grid.char("ក")?.sub ?: "គ" else "")
                Tip.DIACRITIC, Tip.KHMERISM_DIACRITIC -> {
                    Line(if (p < 0.05f) "" else if (p < 0.8f) "ក" else "ក៏")
                }
                Tip.KHMERISM_STOP -> Line(if (p > 0.65f) "ទៅ។" else "ទៅ")
                Tip.KHMERISM_DIGIT -> Line(if (p > 0.65f) "១" else "")
                Tip.PASTE, Tip.HIDE_KEYBOARD -> Line("")
                Tip.DOUBLE_VOWEL -> Line(if (p < 0.05f) "" else if (p < 0.3f) "ក" else if (p < 0.5f) "កា" else "កាំ")
                Tip.KHNHOM -> Line(if (p < 0.15f) "" else if (p < 0.45f) "ញ" else "ខ្ញុំ")
                Tip.DOUBLE_STOP -> Line(if (p < 0.15f) "" else if (p < 0.35f) "។" else "៕")
                Tip.ROMAN -> Line(if (p < 0.6f) "sneha".take(kotlin.math.ceil(5 * seg(0.05f, 0.45f)).toInt()) else "ស្នេហា")
                Tip.SWIPE -> Line(if (p < 0.65f) "" else "ខ្មែរ")
                Tip.LOGO -> Line(t("Quick settings"))
                Tip.TEACH -> Line(if (p < 0.4f) "" else if (p < 0.7f) "kdam → ក្ដា" else "kdam → ក្ដាម")
                Tip.EMOJI_SEARCH -> Line(if (p > 0.75f) "🐈" else "")
            }
        }
        DemoStrip(tip, p)
        Box(Modifier.graphicsLayer { if (tip == Tip.HIDE_KEYBOARD) alpha = if (p < 0.85f) 1 - seg(0.55f, 0.75f) else seg(0.85f, 1f) }) {
        GridPreview(grid, pressed, finger,
            if (tip == Tip.SWIPE && within(0.1f, 0.65f)) listOf("ខ", "ម", "ែ", "រ") to seg(0.1f, 0.6f) else null,
            if (language == "khmer") "ខ្មែរ" else "English",
            hold = if (within(0.4f, 0.8f)) when (tip) {
                Tip.LONG_PRESS -> grid.char("ផ")?.let { HoldPreview(it, "ៀ", seg(0.5f, 0.65f)) }
                Tip.DIACRITIC -> adaptedMark?.let { HoldPreview(it, "៏", seg(0.5f, 0.65f)) }
                else -> null
            } else null)
        }
    }
}

/** The current smartbar: logo, three candidates and mic; logo opens the quick strip. */
@Composable
private fun DemoStrip(tip: Tip, p: Float) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().height(36.dp), verticalAlignment = Alignment.CenterVertically) {
        if (tip == Tip.EMOJI_SEARCH) {
            Icon(painterResource(R.drawable.ic_close), null, Modifier.size(22.dp), tint = colors.onSurface)
            val query = "cat".take(kotlin.math.ceil(3 * ((p - 0.1f) / 0.4f).coerceIn(0f, 1f)).toInt())
            Text(query.ifEmpty { t("Search emoji") }, Modifier.padding(horizontal = 6.dp)
                .background(colors.surfaceBright, CircleShape).padding(horizontal = 8.dp, vertical = 4.dp),
                style = MaterialTheme.typography.labelMedium, maxLines = 1)
            if (p > 0.5f) Text("🐈 🐱 😺", Modifier.weight(1f), maxLines = 1)
        } else {
            Box(Modifier.size(32.dp), contentAlignment = Alignment.Center) {
                Image(painterResource(R.drawable.logo_mark), null, Modifier.size(26.dp).graphicsLayer {
                    val down = tip == Tip.LOGO && p >= 0.2f && p < 0.3f
                    scaleX = if (down) 0.85f else 1f; scaleY = scaleX
                    // The logo follows the finger down, as the real one does.
                    if (tip == Tip.HIDE_KEYBOARD) {
                        val drop = 30 * ((p - 0.2f) / 0.35f).coerceIn(0f, 1f)
                        translationY = drop * density; alpha = (1 - drop / 60).coerceAtLeast(0.3f)
                    }
                })
                if (tip == Tip.LOGO && p >= 0.2f && p < 0.3f)
                    Box(Modifier.size(28.dp).background(colors.onSurface.copy(alpha = 0.25f), CircleShape))
            }
            if (tip == Tip.LOGO && p > 0.35f) {
                listOf("a→ក", "EN", "FR").forEach {
                    Text(it, Modifier.padding(horizontal = 2.dp).background(colors.primaryContainer, CircleShape)
                        .padding(horizontal = 6.dp, vertical = 4.dp), color = colors.onPrimaryContainer,
                        style = MaterialTheme.typography.labelMedium, maxLines = 1)
                }
                Box(Modifier.weight(1f))
                Icon(painterResource(R.drawable.ic_content_paste), null, Modifier.size(22.dp), tint = colors.onSurface)
                Icon(painterResource(R.drawable.ic_settings), null, Modifier.padding(start = 8.dp).size(22.dp), tint = colors.onSurface)
            } else if (tip == Tip.PASTE && p < 0.45f) {
                Row(Modifier.weight(1f).padding(horizontal = 8.dp).background(colors.surfaceBright, RoundedCornerShape(12.dp))
                    .graphicsLayer { val down = p >= 0.3f && p < 0.4f; scaleX = if (down) 0.95f else 1f; scaleY = scaleX }
                    .padding(4.dp), verticalAlignment = Alignment.CenterVertically) {
                    Image(painterResource(R.drawable.ic_clipboard_text_badge), null, Modifier.size(28.dp))
                    Text(t("Text"), Modifier.padding(start = 10.dp), style = MaterialTheme.typography.labelLarge)
                }
            } else {
                val words = when (tip) {
                    Tip.ROMAN -> if (p >= 0.45f && p < 0.6f) listOf("sneha", "ស្នេហា", "ស្នេហ៍") else listOf("the", "to", "that")
                    Tip.SWIPE -> if (p >= 0.65f) listOf("ខ្មែរ", "ខ្មែរយើង", "ខ្មែរណា") else listOf("", "", "")
                    Tip.TEACH -> if (p < 0.4f) listOf("kdam", "kdams") else listOf("", "")
                    else -> listOf("", "", "")
                }
                words.forEachIndexed { i, word ->
                    Box(Modifier.weight(1f).padding(horizontal = 2.dp)
                        .background(if (tip == Tip.ROMAN && i == 1 && p >= 0.45f && p < 0.6f)
                            colors.secondaryContainer else Color.Transparent, CircleShape), contentAlignment = Alignment.Center) {
                        Text(word, Modifier.padding(vertical = 4.dp), style = MaterialTheme.typography.labelMedium, maxLines = 1)
                    }
                }
                if (tip == Tip.TEACH && p < 0.4f) Icon(painterResource(R.drawable.ic_add), null,
                    Modifier.size(if (p >= 0.25f && p < 0.35f) 18.dp else 22.dp), tint = colors.onSurface)
                Icon(painterResource(R.drawable.ic_mic), null, Modifier.size(22.dp), tint = colors.onSurface)
            }
        }
    }
}

@Composable
private fun Line(text: String) = Text(text, style = MaterialTheme.typography.titleLarge)

/** Position the held choices and fingertip relative to their source key. */
data class HoldPreview(val key: KeyModel, val target: String, val progress: Float)

/** The keys, small, laid out as KeyboardView lays them out, with a fingertip on the pressed one. */
@Composable
fun GridPreview(grid: List<List<KeyModel>>, pressed: (KeyModel) -> Boolean, finger: Offset,
                        swipe: Pair<List<String>, Float>? = null, spaceLabel: String? = null, hold: HoldPreview? = null) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    val keyColors = KeyColours(context)
    val typeface = KhmerFonts.current(context)
    val resources = LocalResources.current
    val icons = remember(resources) { listOf(R.drawable.ic_backspace, R.drawable.ic_shift,
        R.drawable.ic_shift_filled, R.drawable.ic_language_switch, R.drawable.ic_keyboard_return,
        R.drawable.ic_mood).associateWith { resources.getDrawable(it, null)!!.mutate() } }
    val rowHeight = if (grid.size > 4) 32.dp else 36.dp
    Canvas(Modifier.fillMaxWidth().height(rowHeight * grid.size + 8.dp)) {
        val unit = size.width / 100
        val rh = rowHeight.toPx()
        val inset = 2.dp.toPx()
        val vInset = 2.5.dp.toPx()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
        var tip: Offset? = null
        var heldOrigin: Offset? = null
        var heldWidth = 0f
        val centres = mutableMapOf<String, Offset>()
        grid.forEachIndexed { r, row ->
            val total = row.sumOf { (it.gapBefore + it.width + it.gapAfter).toDouble() }.toFloat()
            var x = max(0f, (100 - total) / 2) * unit
            for (key in row) {
                x += key.gapBefore * unit
                val topLeft = Offset(x + inset, 3.dp.toPx() + r * rh + vInset)
                val box = Size(key.width * unit - 2 * inset, rh - 2 * vInset)
                val down = pressed(key)
                val enter = key.action == "enter"
                val (fill, ink) = when {
                    down -> colors.primaryContainer to colors.onPrimaryContainer
                    enter -> colors.primary to colors.onPrimary
                    key.icon == "shift.fill" -> colors.primaryContainer to colors.onPrimaryContainer
                    key.special -> colors.secondaryContainer to colors.onSecondaryContainer
                    else -> Color(keyColors.key) to Color(keyColors.text)
                }
                val corner = if (down || enter) box.height / 2 else 6.dp.toPx()
                drawRoundRect(fill, topLeft, box, CornerRadius(corner))
                val icon = when (key.icon) {
                    "delete.left" -> R.drawable.ic_backspace
                    "shift" -> R.drawable.ic_shift
                    "shift.fill" -> R.drawable.ic_shift_filled
                    "arrow.left.arrow.right" -> R.drawable.ic_language_switch
                    "return" -> R.drawable.ic_keyboard_return
                    "akkhara.grinning.face" -> R.drawable.ic_mood
                    else -> null
                }
                if (icon != null) {
                    val drawable = icons.getValue(icon)
                    val half = 8.dp.toPx().toInt()
                    val cx = (topLeft.x + box.width / 2).toInt()
                    val cy = (topLeft.y + box.height / 2).toInt()
                    drawable.setBounds(cx - half, cy - half, cx + half, cy + half)
                    drawable.setTint(ink.toArgb())
                    drawIntoCanvas { drawable.draw(it.nativeCanvas) }
                } else {
                    val text = if (key.action == "space") spaceLabel ?: key.label else key.label
                    paint.color = if (key.action == "space") keyColors.subText else ink.toArgb()
                    paint.typeface = if (text.any { it in '\u1780'..'\u17FF' }) typeface else Typeface.DEFAULT
                    paint.textSize = when {
                        key.action == "space" -> 9.sp.toPx()
                        key.special -> 11.sp.toPx()
                        else -> 15.sp.toPx() * key.fontScale.coerceAtLeast(0.6f)
                    }
                    val room = (box.width - 4.dp.toPx()).coerceAtLeast(1f)
                    val width = paint.measureText(text)
                    if (width > room) paint.textSize *= room / width
                    drawContext.canvas.nativeCanvas.drawText(text, topLeft.x + box.width / 2,
                        topLeft.y + box.height / 2 - (paint.descent() + paint.ascent()) / 2, paint)
                    key.sub?.let {
                        paint.color = keyColors.subText
                        paint.textSize = 7.sp.toPx()
                        paint.textAlign = Paint.Align.RIGHT
                        drawContext.canvas.nativeCanvas.drawText(it, topLeft.x + box.width - 3.dp.toPx(),
                            topLeft.y + 8.dp.toPx(), paint)
                        paint.textAlign = Paint.Align.CENTER
                    }
                    if (key.holdsMore) drawCircle(Color(keyColors.subText), 1.dp.toPx(),
                        topLeft + Offset(4.dp.toPx(), box.height - 4.dp.toPx()))
                }
                if (hold != null && key.text == hold.key.text && key.action == "character") {
                    heldOrigin = topLeft
                    heldWidth = key.width * unit
                }
                if (down && tip == null) tip = topLeft + Offset(box.width / 2, box.height / 2)
                key.text?.let { centres.putIfAbsent(it, topLeft + Offset(box.width / 2, box.height / 2)) }
                x += (key.width + key.gapAfter) * unit
            }
        }
        heldOrigin?.let { origin ->
            val items = hold?.key?.held.orEmpty()
            if (items.isNotEmpty()) {
                val cellWidth = minOf(heldWidth, size.width / items.size)
                val popupWidth = cellWidth * items.size
                val left = origin.x.coerceIn(0f, size.width - popupWidth)
                val top = origin.y - rh * 1.1f
                val target = items.indexOf(hold!!.target).coerceAtLeast(0)
                val travel = target * hold.progress
                val chosen = kotlin.math.round(travel).toInt().coerceIn(items.indices)
                drawRoundRect(Color(keyColors.popup), Offset(left, top), Size(popupWidth, rh), CornerRadius(10.dp.toPx()))
                items.forEachIndexed { i, item ->
                    val center = Offset(left + (i + 0.5f) * cellWidth, top + rh / 2)
                    if (i == chosen) drawCircle(colors.primary, minOf(cellWidth, rh) / 2 - 2.dp.toPx(), center)
                    paint.textAlign = Paint.Align.CENTER
                    paint.textSize = 17.sp.toPx()
                    paint.typeface = typeface
                    paint.color = (if (i == chosen) colors.onPrimary else colors.onSurface).toArgb()
                    drawContext.canvas.nativeCanvas.drawText(item, center.x,
                        center.y - (paint.descent() + paint.ascent()) / 2, paint)
                }
                tip = Offset(left + (travel + 0.5f) * cellWidth, top + rh / 2)
            }
        }
        tip?.let { drawCircle(colors.onSurface.copy(alpha = 0.3f), 13.dp.toPx(), it + Offset(finger.x.dp.toPx(), finger.y.dp.toPx())) }
        // A swipe's trail through its letters, drawn up to how far it has come.
        swipe?.let { (letters, progress) ->
            val points = letters.mapNotNull { centres[it] }
            if (points.size < 2 || progress <= 0f) return@let
            val reach = progress * (points.size - 1)
            var end = points[0]
            for (i in 1 until points.size) {
                val t = (reach - (i - 1)).coerceIn(0f, 1f)
                if (t <= 0f) break
                end = points[i - 1] + (points[i] - points[i - 1]) * t
                drawLine(colors.primary.copy(alpha = 0.8f), points[i - 1], end, 6.dp.toPx(), StrokeCap.Round)
            }
            if (progress < 1f) drawCircle(colors.onSurface.copy(alpha = 0.3f), 13.dp.toPx(), end)
        }
    }
}
