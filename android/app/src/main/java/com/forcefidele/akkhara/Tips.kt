package com.forcefidele.akkhara

import android.graphics.Paint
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
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONArray
import kotlin.math.max

/** The tips, each with a looping demo on the real key layouts (iOS: TipDemo). */
enum class Tip(val text: String, val icon: Int) {
    SWITCH_LANGUAGE("Tap ក/A to switch between Khmer and English.", R.drawable.ic_swap_horiz),
    LONG_PRESS("Touch and hold a key for more characters, such as ៀ on ផ.", R.drawable.ic_touch_app),
    SPACE_SLIDE("Slide along the space bar to move the cursor.", R.drawable.ic_space_bar),
    FLICK("Flick a consonant up to type its subscript, such as ្រ.", R.drawable.ic_arrow_upward),
    FLICK_DOWN("Flick a consonant down to type its shifted character, such as គ on ក.", R.drawable.ic_arrow_downward),
    DIACRITIC("Hold ់ to get the mark that suits the letter before it, such as ៏ after ក.", R.drawable.ic_touch_app),
    DOUBLE_VOWEL("Type a vowel twice to add its final sign: ា ា gives ាំ, and ុ ុ gives ុះ.", R.drawable.ic_repeat),
    KHNHOM("Type ញ then ំ to get ខ្ញុំ in one go.", R.drawable.ic_keyboard_double_arrow_right),
    DOUBLE_STOP("Type ។ twice to get ៕, the end-of-text mark.", R.drawable.ic_repeat),
    ROMAN("Type a Khmer word in Latin letters to get it in Khmer script.", R.drawable.ic_translate),
    SWIPE("Swipe across the letters to type a whole word, then tap a suggestion to correct it.", R.drawable.ic_touch_app),
    LOGO("Tap the Akkhara logo for quick settings: Roman → Khmer, the Latin languages and the clipboard.", R.drawable.ic_settings),
    EMOJI_SEARCH("In the emoji panel, tap Search and type to find an emoji.", R.drawable.ic_search),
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

/** 0..1 through a loop of `period` ms, driven by the frame clock. Animations off holds it at 0.75. */
@Composable
fun clock(period: Int): Float {
    val context = LocalContext.current
    val still = remember { Global.getFloat(context.contentResolver, Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
    val p by produceState(if (still) 0.75f else 0f) {
        if (!still) while (true) withFrameMillis { value = (it % period) / period.toFloat() }
    }
    return p
}

fun engineGrid(language: String, page: String, before: String = ""): List<List<KeyModel>> =
    Engine.call("grid", "language" to language, "page" to page, "before" to before).optJSONArray("list")?.let(::gridOf).orEmpty()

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
        Tip.SPACE_SLIDE, Tip.ROMAN, Tip.LOGO, Tip.EMOJI_SEARCH -> "english"
        else -> "khmer"
    }
    val page = if (tip == Tip.KHNHOM) "shift" else "normal"
    val grid = remember(language, page) { engineGrid(language, page) }
    // The ់ key as the keyboard adapts it after ក.
    val adaptedMark = remember(tip) {
        if (tip != Tip.DIACRITIC) return@remember null
        val r = grid.indexOfFirst { row -> row.any { it.text == "់" } }
        if (r < 0) null else engineGrid("khmer", "normal", "ក")[r][grid[r].indexOfFirst { it.text == "់" }]
    }

    val pressed: (KeyModel) -> Boolean = when (tip) {
        Tip.SWITCH_LANGUAGE -> { key -> within(0.3f, 0.45f) && key.action == "modeChange" }
        Tip.LONG_PRESS -> { key -> within(0.1f, 0.8f) && key.text == "ផ" }
        Tip.SPACE_SLIDE -> { key -> within(0.1f, 0.9f) && key.action == "space" }
        Tip.FLICK -> { key -> within(0.2f, 0.7f) && key.text == "រ" }
        Tip.FLICK_DOWN -> { key -> within(0.2f, 0.7f) && key.text == "ក" }
        Tip.DIACRITIC -> { key -> (within(0.05f, 0.15f) && key.text == "ក") || (within(0.3f, 0.8f) && key.text == "់") }
        Tip.DOUBLE_VOWEL -> { key -> (within(0.05f, 0.15f) && key.text == "ក") || ((within(0.3f, 0.4f) || within(0.5f, 0.6f)) && key.text == "ា") }
        Tip.KHNHOM -> { key -> (within(0.15f, 0.3f) && key.text == "ញ") || (within(0.45f, 0.6f) && key.text == "ំ") }
        Tip.DOUBLE_STOP -> { key -> (within(0.15f, 0.25f) || within(0.35f, 0.45f)) && key.text == "។" }
        Tip.SWIPE, Tip.LOGO -> { _ -> false }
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
        Tip.FLICK_DOWN -> Offset(0f, 26 * seg(0.3f, 0.55f))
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
                    if (within(0.4f, 0.8f)) Popup(items, if (p > 0.6f) target else 0)
                    else Line(if (p >= 0.8f) items.getOrElse(target) { "" } else "")
                }
                Tip.SPACE_SLIDE -> {
                    val n = (11 - 6 * seg(0.25f, 0.8f)).toInt()
                    Line("Hello world".let { it.take(n) + "|" + it.drop(n) })
                }
                Tip.FLICK -> Line(if (p > 0.65f) "ក្រ" else "")
                Tip.FLICK_DOWN -> Line(if (p > 0.65f) grid.char("ក")?.sub ?: "គ" else "")
                Tip.DIACRITIC -> {
                    val items = adaptedMark?.held.orEmpty()
                    if (within(0.4f, 0.8f)) Popup(items, items.indexOf("៏").takeIf { it >= 0 && p > 0.6f } ?: 0)
                    else Line(if (p < 0.05f) "" else if (p < 0.8f) "ក" else "ក៏")
                }
                Tip.DOUBLE_VOWEL -> Line(if (p < 0.05f) "" else if (p < 0.3f) "ក" else if (p < 0.5f) "កា" else "កាំ")
                Tip.KHNHOM -> Line(if (p < 0.15f) "" else if (p < 0.45f) "ញ" else "ខ្ញុំ")
                Tip.DOUBLE_STOP -> Line(if (p < 0.15f) "" else if (p < 0.35f) "។" else "៕")
                Tip.ROMAN -> Line(if (p < 0.6f) "sneha".take(kotlin.math.ceil(5 * seg(0.05f, 0.45f)).toInt()) else "ស្នេហា")
                Tip.SWIPE -> Line(if (p < 0.65f) "" else "ខ្មែរ")
                Tip.LOGO -> Row(verticalAlignment = Alignment.CenterVertically) {
                    Image(painterResource(R.drawable.logo_mark), null, Modifier.size(32.dp).graphicsLayer {
                        val down = if (within(0.2f, 0.3f)) 0.85f else 1f
                        scaleX = down; scaleY = down
                    })
                    if (p > 0.35f) listOf("a→ក", "EN", "FR", "📋", "⚙").forEach {
                        Text(it, Modifier.padding(horizontal = 10.dp), style = MaterialTheme.typography.titleMedium)
                    } else listOf("the", "to", "that").forEach {
                        Text(it, Modifier.padding(horizontal = 18.dp), style = MaterialTheme.typography.titleMedium)
                    }
                }
                Tip.EMOJI_SEARCH -> {
                    val query = "cat".take(kotlin.math.ceil(3 * seg(0.1f, 0.5f)).toInt())
                    Line("🔍 $query  " + if (p > 0.5f) "🐈 🐱 😺 🐈‍⬛" else "")
                }
            }
        }
        GridPreview(grid, pressed, finger, if (tip == Tip.SWIPE) listOf("ខ", "ម", "េ", "រ") to seg(0.1f, 0.6f) else null)
    }
}

@Composable
private fun Line(text: String) = Text(text, style = MaterialTheme.typography.titleLarge)

/** A key's hold popup, its choice in a circle as the keyboard draws it. */
@Composable
private fun Popup(items: List<String>, chosen: Int) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.background(colors.surfaceBright, RoundedCornerShape(12.dp)).padding(2.dp)) {
        items.forEachIndexed { i, item ->
            Box(Modifier.size(36.dp).background(if (i == chosen) colors.primary else Color.Transparent, CircleShape),
                contentAlignment = Alignment.Center) {
                Text(item, fontSize = 18.sp, color = if (i == chosen) colors.onPrimary else colors.onSurface)
            }
        }
    }
}

/** The keys, small, laid out as KeyboardView lays them out, with a fingertip on the pressed one. */
@Composable
fun GridPreview(grid: List<List<KeyModel>>, pressed: (KeyModel) -> Boolean, finger: Offset,
                        swipe: Pair<List<String>, Float>? = null) {
    val colors = MaterialTheme.colorScheme
    val rowHeight = 34.dp
    Canvas(Modifier.fillMaxWidth().height(rowHeight * grid.size)) {
        val unit = size.width / 100
        val rh = rowHeight.toPx()
        val inset = 2.dp.toPx()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
        var tip: Offset? = null
        val centres = mutableMapOf<String, Offset>()
        grid.forEachIndexed { r, row ->
            val total = row.sumOf { (it.gapBefore + it.width + it.gapAfter).toDouble() }.toFloat()
            var x = max(0f, (100 - total) / 2) * unit
            for (key in row) {
                x += key.gapBefore * unit
                val topLeft = Offset(x + inset, r * rh + inset)
                val box = Size(key.width * unit - 2 * inset, rh - 2 * inset)
                val down = pressed(key)
                val enter = key.action == "enter"
                val (fill, ink) = when {
                    down -> colors.primaryContainer to colors.onPrimaryContainer
                    enter -> colors.primary to colors.onPrimary
                    key.special -> colors.secondaryContainer to colors.onSecondaryContainer
                    else -> colors.surfaceBright to colors.onSurface
                }
                val corner = if (down || enter) box.height / 2 else 6.dp.toPx()
                drawRoundRect(fill, topLeft, box, CornerRadius(corner))
                paint.color = ink.toArgb()
                paint.textSize = if (key.special) 14.sp.toPx() else 15.sp.toPx() * key.fontScale.coerceIn(0.6f, 1f)
                drawContext.canvas.nativeCanvas.drawText(label(key), topLeft.x + box.width / 2,
                    topLeft.y + box.height / 2 - (paint.descent() + paint.ascent()) / 2, paint)
                if (down && tip == null) tip = topLeft + Offset(box.width / 2, box.height / 2)
                key.text?.let { centres.putIfAbsent(it, topLeft + Offset(box.width / 2, box.height / 2)) }
                x += (key.width + key.gapAfter) * unit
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

private fun label(key: KeyModel) = when (key.icon) {
    "delete.left" -> "⌫"
    "shift", "shift.fill" -> "⇧"
    "return" -> "↵"
    "akkhara.grinning.face" -> "☺"
    "arrow.left.arrow.right" -> "ក/A"
    "space" -> ""
    else -> if (key.action == "space") "" else key.label
}
