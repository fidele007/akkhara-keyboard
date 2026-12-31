package com.forcefidele.akkhara

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.TextPaint
import android.text.TextUtils
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import kotlin.math.abs

/** The Khmer typefaces the app offers (KeyboardFont), from the bundled files. */
object KhmerFonts {
    val choices = linkedMapOf("system" to "System", "googleSans" to "Google Sans", "battambang" to "Battambang")
    private val files = mapOf("googleSans" to "fonts/GoogleSans-Regular.ttf", "battambang" to "fonts/Battambang-Regular.ttf")
    private val cache = mutableMapOf<String, Typeface>()

    fun typeface(context: Context, id: String): Typeface? =
        files[id]?.let { cache.getOrPut(id) { Typeface.createFromAsset(context.assets, it) } }

    fun current(context: Context) = typeface(context, Settings.prefs(context).getString(Settings.FONT, "system")!!)
}

private fun View.dp(value: Int) = (value * resources.displayMetrics.density).toInt()

private fun pill(colour: Int, radius: Float) = GradientDrawable().apply { cornerRadius = radius; setColor(colour) }

private fun View.tapped(action: () -> Unit) = setOnClickListener {
    it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
    action()
}

/** Tap for quick settings; drag down to dismiss from either smartbar strip. */
@SuppressLint("ClickableViewAccessibility")
internal fun keyboardLogo(context: Context, onTap: () -> Unit, onDismiss: () -> Unit) = ImageView(context).apply {
    setImageResource(R.drawable.logo_mark)
    scaleType = ImageView.ScaleType.FIT_CENTER
    setPadding(dp(8), dp(8), dp(8), dp(8))
    // Key events (a hardware keyboard, adb) focus the bar's first clickable view, and the
    // system paints a grey highlight tile over it.
    defaultFocusHighlightEnabled = false
    contentDescription = t("Quick settings")
    tapped(onTap)
    val slop = ViewConfiguration.get(context).scaledTouchSlop
    var startX = 0f
    var startY = 0f
    var moved = false
    setOnTouchListener { view, event ->
        // Raw coordinates stay stable while the logo follows the finger.
        val dx = event.rawX - startX
        val dy = event.rawY - startY
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                startX = event.rawX
                startY = event.rawY
                moved = false
                view.isPressed = true
            }
            MotionEvent.ACTION_MOVE -> {
                moved = moved || abs(dx) > slop || abs(dy) > slop
                view.isPressed = !moved
                val drop = if (dy > abs(dx)) dy.coerceAtMost(dp(60).toFloat()) else 0f
                view.translationY = drop
                view.alpha = (1 - drop / dp(60)).coerceAtLeast(0.3f)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                view.translationY = 0f
                view.alpha = 1f
                view.isPressed = false
                if (event.actionMasked == MotionEvent.ACTION_UP) {
                    if (dy > dp(24) && dy > abs(dx)) onDismiss()
                    else if (!moved && abs(dx) <= slop && abs(dy) <= slop) view.performClick()
                }
            }
        }
        true
    }
}

/** An icon button drawn in the keyboard's colours. */
private fun iconButton(context: Context, icon: Int, tint: Int, action: () -> Unit) = ImageView(context).apply {
    setImageResource(icon)
    setColorFilter(tint)
    scaleType = ImageView.ScaleType.CENTER
    tapped(action)
}

/**
 * In place of the suggestion bar while searching emoji: the query, typed on
 * the keys below, and the emoji it finds (EmojiCatalog.search).
 */
@SuppressLint("ViewConstructor")
class EmojiSearchStrip(context: Context, private val tones: (String) -> List<String>, private val onEmoji: (String) -> Unit,
                       onClose: () -> Unit) : LinearLayout(context) {
    private val colours = KeyColours(context)
    private val query = TextView(context).apply {
        textSize = 15f
        gravity = Gravity.CENTER_VERTICAL
        setPadding(dp(14), 0, dp(14), 0)
        maxWidth = dp(150)
        ellipsize = TextUtils.TruncateAt.START
        isSingleLine = true
        background = pill(colours.key, dp(100).toFloat())
    }
    private val results = LinearLayout(context).apply { orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }

    init {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        setBackgroundColor(colours.plate)
        addView(iconButton(context, R.drawable.ic_close, colours.plateText, onClose).apply {
            contentDescription = t("Cancel")
        }, LayoutParams(dp(44), dp(48)))
        addView(query, LayoutParams(LayoutParams.WRAP_CONTENT, dp(36)))
        addView(HorizontalScrollView(context).apply {
            isHorizontalScrollBarEnabled = false
            addView(results)
        }, LayoutParams(0, dp(48), 1f))
    }

    fun show(text: String, emoji: List<String>) {
        query.text = text.ifEmpty { t("Search emoji") }
        query.setTextColor(if (text.isEmpty()) colours.plateSubText else colours.plateText)
        results.removeAllViews()
        for (item in emoji) results.addView(TextView(context).apply {
            this.text = EmojiMemory.toned(context, item)
            textSize = 26f
            gravity = Gravity.CENTER
            tapped { onEmoji(this.text.toString()) }
            val choices = tones(item)
            if (choices.isNotEmpty()) setOnLongClickListener {
                showSkinTones(this, item, choices) { tone -> this.text = tone; onEmoji(tone) }
                true
            }
        }, LayoutParams(dp(48), dp(48)))
        (results.parent as HorizontalScrollView).scrollTo(0, 0)
    }
}

/**
 * Quick settings, behind the logo at the start of the bar: Roman → Khmer and
 * the Latin languages as toggles, the clipboard, and the app.
 */
@SuppressLint("ViewConstructor")
class QuickStrip(
    context: Context,
    private val onClose: () -> Unit,
    private val onDismiss: () -> Unit,
    private val onClipboard: () -> Unit,
    private val onSettings: () -> Unit,
    private val onChanged: () -> Unit,
    private val onColours: () -> Unit = {},
) : LinearLayout(context) {
    private val colours = KeyColours(context)

    init {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        setBackgroundColor(colours.plate)
        refresh()
    }

    fun refresh() {
        removeAllViews()
        addView(keyboardLogo(context, onClose, onDismiss), LayoutParams(dp(48), dp(48)))
        val prefs = Settings.prefs(context)
        chip("a→ក", Settings.flag(context, Settings.ROMAN_CORRECTION), "Roman → ខ្មែរ") {
            prefs.edit().putBoolean(Settings.ROMAN_CORRECTION, !Settings.flag(context, Settings.ROMAN_CORRECTION)).apply()
        }
        val enabled = Settings.latinLanguages(context)
        for (code in Settings.latinLanguageNames.keys) chip(code.uppercase(), code in enabled, Settings.latinLanguageNames.getValue(code)) {
            val now = Settings.latinLanguages(context)
            val next = if (code in now) now - code else now + code
            prefs.edit().putString(Settings.LATIN_LANGUAGES, next.joinToString(",")).apply()
        }
        chip("abc", Settings.flag(context, Settings.AUTO_CORRECTION), "Auto-Correct", underlined = true) {
            prefs.edit().putBoolean(Settings.AUTO_CORRECTION, !Settings.flag(context, Settings.AUTO_CORRECTION)).apply()
        }
        addView(View(context), LayoutParams(0, 1, 1f))
        addView(iconButton(context, R.drawable.ic_palette, colours.plateText, onColours).apply {
            contentDescription = t("Theme")
        }, LayoutParams(dp(48), dp(48)))
        addView(iconButton(context, R.drawable.ic_content_paste, colours.plateText, onClipboard).apply {
            contentDescription = t("Clipboard")
        }, LayoutParams(dp(48), dp(48)))
        addView(iconButton(context, R.drawable.ic_settings, colours.plateText, onSettings).apply {
            contentDescription = t("Settings")
        }, LayoutParams(dp(48), dp(48)))
    }

    /** A toggle; a brief toast says what it just did, as on iOS. [name] is what the toast and TalkBack call it. */
    private fun chip(label: String, on: Boolean, name: String, underlined: Boolean = false, toggle: () -> Unit) = addView(TextView(context).apply {
        text = label
        contentDescription = t(name)
        if (underlined) paintFlags = paintFlags or android.graphics.Paint.UNDERLINE_TEXT_FLAG
        textSize = 15f
        gravity = Gravity.CENTER
        setPadding(dp(14), 0, dp(14), 0)
        setTextColor(if (on) colours.onPressed else colours.plateText)
        background = if (on) pill(colours.pressed, dp(100).toFloat()) else null
        tapped {
            toggle(); onChanged(); refresh()
            android.widget.Toast.makeText(context, "${t(name)}: ${t(if (on) "Off" else "On")}", android.widget.Toast.LENGTH_SHORT).show()
        }
    }, LayoutParams(LayoutParams.WRAP_CONTENT, dp(36)).apply { marginEnd = dp(4) })
}

/**
 * The clipboard history in place of the keys: pinned snippets, then what was
 * copied in the last day. A tap pastes; the pin keeps an item.
 */
@SuppressLint("ViewConstructor")
class ClipboardPanel(
    context: Context,
    items: List<Pair<String, Boolean>>,
    private val onPaste: (String) -> Unit,
    private val onPin: (Int, Boolean) -> Unit,
    private val onDelete: (Int) -> Unit,
    onClose: () -> Unit,
    current: List<ClipboardContent> = emptyList(),
    private val onCurrentPaste: (ClipboardContent) -> Unit = {},
) : LinearLayout(context) {
    private val colours = KeyColours(context)
    private val list = LinearLayout(context).apply { orientation = VERTICAL; setPadding(dp(8), 0, dp(8), dp(8)) }

    init {
        orientation = VERTICAL
        setBackgroundColor(colours.plate)
        addView(LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(TextView(context).apply {
                text = t("Clipboard")
                textSize = 16f
                setTextColor(colours.plateText)
                setPadding(dp(16), 0, 0, 0)
            }, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            addView(TextView(context).apply {
                text = "ABC"
                textSize = 15f
                gravity = Gravity.CENTER
                setTextColor(colours.onSpecial)
                background = pill(colours.special, dp(100).toFloat())
                tapped(onClose)
            }, LayoutParams(dp(72), dp(36)).apply { marginEnd = dp(8) })
        }, LayoutParams(LayoutParams.MATCH_PARENT, dp(48)))
        addView(ScrollView(context).apply { addView(list) }, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        show(items, current)
    }

    fun show(items: List<Pair<String, Boolean>>, current: List<ClipboardContent> = emptyList()) {
        list.removeAllViews()
        current.filter { it !is ClipboardContent.Text || items.none { saved -> saved.first == it.value } }.forEach { item ->
            list.addView(TextView(context).apply {
                text = when (item) {
                    is ClipboardContent.Text -> item.value
                    is ClipboardContent.Image -> t("Paste image")
                }
                maxLines = 2
                ellipsize = TextUtils.TruncateAt.END
                textSize = 15f
                setTextColor(colours.plateText)
                setPadding(dp(14), dp(14), dp(14), dp(14))
                background = pill(colours.key, dp(16).toFloat())
                tapped { onCurrentPaste(item) }
            }, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { topMargin = dp(4) })
        }
        if (items.isEmpty() && current.isEmpty()) list.addView(TextView(context).apply {
            text = t("Copy text, a link or an image to paste it here.")
            setTextColor(colours.plateSubText)
            gravity = Gravity.CENTER
            setPadding(dp(24), dp(32), dp(24), dp(32))
        })
        items.forEachIndexed { i, (text, pinned) ->
            list.addView(LinearLayout(context).apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                background = pill(colours.key, dp(16).toFloat())
                addView(TextView(context).apply {
                    this.text = text
                    maxLines = 2
                    ellipsize = TextUtils.TruncateAt.END
                    setTextColor(colours.plateText)
                    textSize = 15f
                    setPadding(dp(14), dp(10), dp(4), dp(10))
                }, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
                addView(iconButton(context, if (pinned) R.drawable.ic_push_pin_filled else R.drawable.ic_push_pin,
                    if (pinned) colours.accent else colours.plateSubText) { onPin(i, !pinned) }, LayoutParams(dp(44), dp(44)))
                addView(iconButton(context, R.drawable.ic_delete, colours.plateSubText) { onDelete(i) }, LayoutParams(dp(44), dp(44)))
                tapped { onPaste(text) }
            }, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { topMargin = dp(4) })
        }
    }
}

/**
 * Dictation in place of the keys: what's heard so far, a meter that follows
 * the voice, and cancel or done (iOS: the keyboard's dictation panel).
 */
@SuppressLint("ViewConstructor")
class DictationPanel(context: Context, onCancel: () -> Unit, onDone: () -> Unit,
                     onLanguage: (String) -> Unit = {}) : LinearLayout(context) {
    private val colours = KeyColours(context)
    private val status = TextView(context).apply {
        textSize = 15f
        gravity = Gravity.CENTER
        setTextColor(colours.plateSubText)
    }
    private val heard = TextView(context).apply {
        textSize = 22f
        gravity = Gravity.CENTER
        setTextColor(colours.plateText)
        // Khmer lines are tall and stack subscripts: no line cap, extra room below the last line.
        setPadding(dp(16), dp(4), dp(16), dp(12))
    }
    /** The words scroll, pinned to the newest, so a long phrase is never clipped. */
    private val heardScroll = android.widget.ScrollView(context).apply {
        isVerticalScrollBarEnabled = false
        addView(heard, android.view.ViewGroup.LayoutParams(android.view.ViewGroup.LayoutParams.MATCH_PARENT, android.view.ViewGroup.LayoutParams.WRAP_CONTENT))
    }
    /** The chosen Khmer font for "ខ្មែរ" (iOS: KeyboardFont); null is the system font. */
    private fun languageTypeface(code: String) = if (code == "km") KhmerFonts.current(context) else null

    /** The downloaded languages under the pill, the current one ticked. */
    private fun languageMenu(anchor: View, languages: List<String>, current: String, pick: (String) -> Unit) {
        val column = LinearLayout(context).apply {
            orientation = VERTICAL
            background = pill(colours.key, dp(12).toFloat())
            setPadding(0, dp(6), 0, dp(6))
        }
        val popup = android.widget.PopupWindow(column, LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, true)
        popup.elevation = dp(8).toFloat()
        for (code in languages) column.addView(TextView(context).apply {
            text = (if (code == current) "✓  " else "     ") + Dictation.languageName(code)
            textSize = 16f
            typeface = languageTypeface(code)
            setTextColor(colours.text)
            setPadding(dp(16), dp(10), dp(24), dp(10))
            tapped { popup.dismiss(); if (code != current) pick(code) }
        }, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        popup.showAsDropDown(anchor)
    }
    private val meter = View(context).apply { background = pill(colours.accent, dp(100).toFloat()) }

    init {
        orientation = VERTICAL
        gravity = Gravity.CENTER_HORIZONTAL
        setBackgroundColor(colours.plate)
        addView(status, LayoutParams(LayoutParams.MATCH_PARENT, dp(32)).apply { topMargin = dp(4) })
        // Shown when more than one language's model is on the phone; a tap lists them.
        val languages = Dictation.languages(context)
        if (languages.size > 1) addView(TextView(context).apply {
            textSize = 15f
            gravity = Gravity.CENTER
            setTextColor(colours.onSpecial)
            background = pill(colours.special, dp(100).toFloat())
            setPadding(dp(16), 0, dp(10), 0)
            text = Dictation.languageName(Dictation.language)
            typeface = languageTypeface(Dictation.language)
            contentDescription = t("Dictation language")
            val chevron = context.getDrawable(R.drawable.ic_expand_more)!!.mutate()
            chevron.setTint(colours.onSpecial)
            chevron.setBounds(0, 0, dp(18), dp(18))
            setCompoundDrawables(null, null, chevron, null)
            compoundDrawablePadding = dp(4)
            var current = Dictation.language
            tapped { languageMenu(this, languages, current) { code ->
                current = code
                text = Dictation.languageName(code)
                typeface = languageTypeface(code)
                onLanguage(code)
            } }
        }, LayoutParams(LayoutParams.WRAP_CONTENT, dp(36)))
        addView(heardScroll, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        addView(meter, LayoutParams(dp(24), dp(8)).apply { bottomMargin = dp(16) })
        addView(LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER
            addView(iconButton(context, R.drawable.ic_close, colours.onSpecial, onCancel).apply {
                background = pill(colours.special, dp(100).toFloat())
                contentDescription = t("Cancel")
            }, LayoutParams(dp(72), dp(52)).apply { marginEnd = dp(24) })
            addView(iconButton(context, R.drawable.ic_check, colours.onAccent, onDone).apply {
                background = pill(colours.accent, dp(100).toFloat())
                contentDescription = t("Done")
            }, LayoutParams(dp(72), dp(52)))
        }, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(16) })
        listening()
    }

    fun listening() { status.text = t("Listening…") }

    fun writing() { status.text = t("Writing…") }

    fun show(text: String) {
        heard.text = text
        heardScroll.post { heardScroll.fullScroll(View.FOCUS_DOWN) }
    }

    /** The meter's width follows the voice. */
    fun level(level: Float) {
        meter.layoutParams = meter.layoutParams.apply { width = dp(24) + (Dictation.meter(level) * dp(200)).toInt() }
    }
}

/** Local transcript editor: Akkhara's keys edit this connection until Insert is tapped. */
@SuppressLint("ViewConstructor")
/** A word of dictated text worth a second look, as [start, end) in the transcript, and what it may have been. */
class Doubt(val start: Int, val end: Int, val alternatives: List<String>)

/** Marks a doubted word in the editor: underlined, and tapping it offers [alternatives]. */
private class DoubtSpan(val alternatives: List<String>) : android.text.style.UnderlineSpan()

class DictationReview(context: Context, text: String, onCancel: () -> Unit, onInsert: (String) -> Unit,
                      onSelection: () -> Unit, private val onEdit: (Boolean) -> Unit = {},
                      doubts: List<Doubt> = emptyList()) : LinearLayout(context) {
    private var editing = false
    private lateinit var choices: android.widget.HorizontalScrollView
    private val choiceRow = LinearLayout(context)
    private val reviewHistory = java.util.ArrayDeque<android.text.SpannableStringBuilder>()
    private lateinit var undoCorrection: android.widget.Button
    private var touchX = 0f
    private var touchY = 0f

    /** The doubtful word under a tap, or null. */
    private fun doubtAt(offset: Int): DoubtSpan? {
        val spannable = editor.text
        return spannable.getSpans(maxOf(offset - 1, 0), minOf(offset + 1, spannable.length), DoubtSpan::class.java)
            .firstOrNull { spannable.getSpanStart(it) <= offset && offset <= spannable.getSpanEnd(it) }
    }

    /** A tap on the transcript at character [offset]: a doubted word offers its alternatives, anything else starts editing. */
    internal fun tapAt(offset: Int) {
        val doubt = if (editing) null else doubtAt(offset)
        if (doubt != null) offerChoices(doubt) else beginEditing()
    }

    private fun offerChoices(doubt: DoubtSpan) {
        val colours = KeyColours(context)
        choiceRow.removeAllViews()
        for (word in doubt.alternatives) {
            choiceRow.addView(TextView(context).apply {
                this.text = word
                textSize = 17f
                typeface = KhmerFonts.current(context)
                setTextColor(colours.onSpecial)
                background = pill(colours.special, dp(18).toFloat())
                gravity = Gravity.CENTER
                minHeight = dp(48)
                setPadding(dp(14), 0, dp(14), 0)
                tapped {
                    val spannable = editor.text
                    val start = spannable.getSpanStart(doubt)
                    val end = spannable.getSpanEnd(doubt)
                    if (start >= 0) {
                        reviewHistory.addLast(android.text.SpannableStringBuilder(spannable))
                        spannable.removeSpan(doubt)
                        spannable.getSpans(start, end, android.text.style.ForegroundColorSpan::class.java).forEach { spannable.removeSpan(it) }
                        spannable.getSpans(start, end, android.text.style.BackgroundColorSpan::class.java).forEach { spannable.removeSpan(it) }
                        spannable.replace(start, end, word)
                        undoCorrection.isEnabled = true
                    }
                    choices.visibility = View.GONE
                }
            }, LayoutParams(LayoutParams.WRAP_CONTENT, dp(48)).apply { marginEnd = dp(8) })
        }
        choices.visibility = View.VISIBLE
    }
    private lateinit var header: LinearLayout
    private lateinit var done: ImageView

    private fun beginEditing() {
        if (editing) return
        editing = true
        reviewHistory.clear()
        undoCorrection.isEnabled = false
        header.visibility = View.GONE
        choices.visibility = View.GONE
        done.visibility = View.VISIBLE
        editor.maxLines = 2
        editor.gravity = Gravity.CENTER_VERTICAL or Gravity.START
        editor.isFocusableInTouchMode = true
        editor.isCursorVisible = true
        onEdit(true)
        editor.requestFocus()
    }

    private fun finishEditing() {
        editing = false
        editor.clearFocus()
        editor.isFocusable = false
        editor.isCursorVisible = false
        editor.maxLines = Int.MAX_VALUE
        header.visibility = View.VISIBLE
        done.visibility = View.GONE
        onEdit(false)
    }

    val editor = object : android.widget.EditText(context) {
        override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
            super.onLayout(changed, left, top, right, bottom)
            // Use the rendered line count so wrapping, font size and screen width are respected.
            val horizontal = if (!editing && layout?.lineCount == 1) Gravity.CENTER_HORIZONTAL else Gravity.START
            val alignment = Gravity.CENTER_VERTICAL or horizontal
            if (gravity != alignment) gravity = alignment
        }

        override fun onSelectionChanged(start: Int, end: Int) {
            super.onSelectionChanged(start, end)
            // Selection changes can occur in the EditText constructor, before the IME owns this view.
            post { onSelection() }
        }
    }.apply {
        inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE
        showSoftInputOnFocus = false
        textSize = 20f
        typeface = KhmerFonts.current(context)
        setTextColor(KeyColours(context).text)
        minLines = 1
        maxLines = Int.MAX_VALUE
        gravity = Gravity.CENTER_VERTICAL or Gravity.START
        background = null
        setPadding(dp(8), dp(8), dp(8), dp(8))
        isFocusable = false
        isCursorVisible = false
        setOnTouchListener { _, event -> touchX = event.x; touchY = event.y; false }
        tapped { tapAt(getOffsetForPosition(touchX, touchY)) }
        contentDescription = t("Dictation transcript")
        setText(text)
        for (doubt in doubts) if (doubt.start in 0 until doubt.end && doubt.end <= text.length) {
            val colours = KeyColours(context)
            this.text.setSpan(DoubtSpan(doubt.alternatives), doubt.start, doubt.end, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            this.text.setSpan(android.text.style.ForegroundColorSpan(colours.onSpecial), doubt.start, doubt.end, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            this.text.setSpan(android.text.style.BackgroundColorSpan(colours.special), doubt.start, doubt.end, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        setSelection(length())
    }
    val connection: android.view.inputmethod.InputConnection =
        editor.onCreateInputConnection(android.view.inputmethod.EditorInfo())!!

    init {
        val colours = KeyColours(context)
        orientation = VERTICAL
        setPadding(dp(8), dp(4), dp(8), dp(4))
        setBackgroundColor(colours.plate)
        header = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(TextView(context).apply {
                this.text = t("Your transcript")
                textSize = 15f
                setTextColor(colours.plateSubText)
            }, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            undoCorrection = android.widget.Button(context).apply {
                this.text = t("Undo")
                contentDescription = t("Undo dictation correction")
                textSize = 14f
                minWidth = 0
                minimumWidth = 0
                setPadding(dp(4), 0, dp(4), 0)
                isEnabled = false
                tapped {
                    if (reviewHistory.isNotEmpty()) {
                        editor.setText(reviewHistory.removeLast())
                        editor.setSelection(editor.length())
                        choices.visibility = View.GONE
                        isEnabled = reviewHistory.isNotEmpty()
                        announceForAccessibility(t("Correction undone"))
                    }
                }
            }
            addView(undoCorrection, LayoutParams(dp(56), dp(48)))
            addView(iconButton(context, R.drawable.ic_close, colours.plateText, onCancel).apply {
                contentDescription = t("Cancel")
            }, LayoutParams(dp(48), dp(48)))
            addView(iconButton(context, R.drawable.ic_edit, colours.plateText, ::beginEditing).apply {
                contentDescription = t("Edit")
            }, LayoutParams(dp(48), dp(48)))
            addView(android.widget.Button(context).apply {
                this.text = t("Insert")
                textSize = 17f
                gravity = Gravity.CENTER
                setTextColor(colours.onAccent)
                background = pill(colours.accent, dp(24).toFloat())
                isFocusable = true
                minWidth = dp(72)
                setPadding(dp(12), 0, dp(12), 0)
                tapped { onInsert(editor.text.toString()) }
            }, LayoutParams(LayoutParams.WRAP_CONTENT, dp(48)).apply { marginStart = dp(8) })
        }
        addView(header, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        choices = android.widget.HorizontalScrollView(context).apply {
            visibility = View.GONE
            isHorizontalScrollBarEnabled = false
            contentDescription = t("Other words it may have been")
            addView(choiceRow)
        }
        addView(choices, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        done = iconButton(context, R.drawable.ic_check, colours.onAccent, ::finishEditing).apply {
            contentDescription = t("Done")
            background = pill(colours.accent, dp(24).toFloat())
            visibility = View.GONE
        }
        addView(LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(editor, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
            addView(done, LayoutParams(dp(48), dp(48)))
        }, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
    }
}


/**
 * Pick the keyboard's colours on the keyboard itself, in place of the keys: sample
 * keys, a Keys / Background switch, presets and red/green/blue sliders. The panel is
 * painted in the colours being chosen, so a drag shows at once; Done rebuilds the real
 * keyboard with them.
 */
@SuppressLint("ViewConstructor")
class ColourPanel(context: Context, private val onDone: () -> Unit) : LinearLayout(context) {
    private var keys = Settings.themeKeyColor(context)
    private var plate = Settings.plateColor(context)
    private var editingKeys = true
    private val samples = List(6) { TextView(context) }
    private val chips = listOf("Keys", "Background").map { TextView(context) }
    private val presetViews = PRESETS.map { TextView(context) }
    private val labels = List(3) { TextView(context) }
    private val bars = List(3) { SeekBar(context) }
    private val reset = TextView(context)
    private val done = TextView(context)

    init {
        orientation = VERTICAL
        setPadding(dp(12), dp(8), dp(12), dp(4))
        val sampleRow = LinearLayout(context)
        "qwerty".forEachIndexed { i, letter ->
            samples[i].apply { text = letter.toString(); textSize = 20f; gravity = Gravity.CENTER }
            sampleRow.addView(samples[i], LayoutParams(0, dp(36), 1f).apply { marginEnd = if (i < 5) dp(5) else 0 })
        }
        addView(sampleRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        val chipRow = LinearLayout(context)
        chips.forEachIndexed { i, chip ->
            chip.apply { text = t(if (i == 0) "Keys" else "Background"); textSize = 14f; gravity = Gravity.CENTER; setPadding(dp(14), 0, dp(14), 0) }
            chip.tapped { editingKeys = i == 0; refresh() }
            chipRow.addView(chip, LayoutParams(LayoutParams.WRAP_CONTENT, dp(32)).apply { marginEnd = dp(8) })
        }
        reset.apply { text = t("Reset"); textSize = 15f; gravity = Gravity.CENTER; setPadding(dp(8), 0, dp(8), 0) }
        reset.tapped {
            keys = null; plate = null
            Settings.prefs(context).edit().remove(Settings.THEME_KEY_COLOR).remove(Settings.PLATE_COLOR).remove(Settings.PLATE_COLOR_2).remove(Settings.KEY_STYLE).apply()
            refresh()
        }
        done.apply { text = t("Done"); textSize = 16f; typeface = Typeface.DEFAULT_BOLD; gravity = Gravity.CENTER; setPadding(dp(16), 0, dp(16), 0) }
        done.tapped(onDone)
        // Reset and Done share the chips' row so they stay on screen on a short keyboard.
        chipRow.addView(View(context), LayoutParams(0, 1, 1f))
        chipRow.addView(reset, LayoutParams(LayoutParams.WRAP_CONTENT, dp(32)))
        chipRow.addView(done, LayoutParams(LayoutParams.WRAP_CONTENT, dp(32)))
        addView(chipRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { topMargin = dp(6) })

        val presetRow = LinearLayout(context)
        presetViews.forEachIndexed { i, view ->
            view.gravity = Gravity.CENTER
            view.tapped { set(PRESETS[i]) }
            presetRow.addView(view, LayoutParams(dp(30), dp(30)).apply { marginEnd = dp(10) })
        }
        addView(presetRow, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { topMargin = dp(6) })

        listOf("Red", "Green", "Blue").forEachIndexed { i, name ->
            val row = LinearLayout(context).apply { gravity = Gravity.CENTER_VERTICAL }
            labels[i].apply { text = t(name); textSize = 14f }
            row.addView(labels[i], LayoutParams(dp(64), LayoutParams.WRAP_CONTENT))
            bars[i].apply {
                max = 255
                setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                    override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                        if (!fromUser) return
                        val shift = 16 - 8 * i
                        set((shown() and (0xFF shl shift).inv()) or (progress shl shift))
                    }
                    override fun onStartTrackingTouch(bar: SeekBar) {}
                    override fun onStopTrackingTouch(bar: SeekBar) {}
                })
            }
            row.addView(bars[i], LayoutParams(0, dp(32), 1f))
            addView(row, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }

        refresh()
    }

    private fun current() = if (editingKeys) keys else plate
    private fun shown() = current() ?: if (editingKeys) 0xFFFFFF else 0xDFDFE5

    private fun set(value: Int) {
        if (editingKeys) keys = value else plate = value
        Settings.prefs(context).edit().putInt(if (editingKeys) Settings.THEME_KEY_COLOR else Settings.PLATE_COLOR, value).apply()
        refresh()
    }

    /** Repaint the panel in the colours chosen so far. */
    private fun refresh() {
        val plateRgb = plate ?: 0xDFDFE5
        val keyRgb = keys ?: 0xFFFFFF
        val onPlate = textOn(plateRgb)
        setBackgroundColor(opaque(plateRgb))
        for (sample in samples) {
            sample.background = pill(opaque(keyRgb), dp(8).toFloat())
            sample.setTextColor(textOn(keyRgb))
        }
        chips.forEachIndexed { i, chip ->
            val selected = (i == 0) == editingKeys
            chip.setTextColor(onPlate)
            chip.background = if (selected) pill((onPlate and 0xFFFFFF) or 0x33000000, dp(100).toFloat()) else null
        }
        presetViews.forEachIndexed { i, view ->
            view.background = pill(opaque(PRESETS[i]), dp(15).toFloat())
            view.text = if (current() == PRESETS[i]) "✓" else ""
            view.setTextColor(textOn(PRESETS[i]))
        }
        labels.forEach { it.setTextColor(onPlate) }
        bars.forEachIndexed { i, bar -> bar.progress = shown() shr (16 - 8 * i) and 0xFF }
        reset.setTextColor(onPlate)
        done.setTextColor(onPlate)
        reset.visibility = if (keys == null && plate == null) INVISIBLE else VISIBLE
    }

    private companion object {
        val PRESETS = listOf(0xFFFFFF, 0xF2C94C, 0xF2994A, 0xEB5757, 0xBB6BD9, 0x2F80ED, 0x27AE60, 0x333333)
    }
}

/**
 * The candidates the bar had no slot for, in a grid over the keys: grouped by script (the
 * leading one first, emoji last), equal-width columns fitted to the widest word.
 */
class MorePanel(
    context: Context,
    words: List<String>,
    khmerTypeface: Typeface?,
    /** The plus ending the list ("none of these"): type the Khmer for the roman word. Null: no plus. */
    onTeach: (() -> Unit)? = null,
    private val onPick: (String) -> Unit,
) : ScrollView(context) {
    init {
        val colours = KeyColours(context)
        setBackgroundColor(colours.plate)
        fun script(word: String) = when {
            android.icu.lang.UCharacter.hasBinaryProperty(word.codePointAt(0), android.icu.lang.UProperty.EMOJI_PRESENTATION) -> 2
            word.any { it in '\u1780'..'\u17FF' } -> 0
            else -> 1
        }
        val lead = words.map(::script).firstOrNull { it != 2 } ?: 0
        // A null cell is the plus.
        val sorted = listOf(lead, 1 - lead, 2).map<Int, List<String?>> { group -> words.filter { script(it) == group } }
            .filter { it.isNotEmpty() }
        val groups = if (onTeach == null) sorted
            else if (sorted.isEmpty()) listOf(listOf(null)) else sorted.dropLast(1) + listOf(sorted.last() + null)
        val paint = TextPaint().apply { textSize = 17 * resources.displayMetrics.scaledDensity }
        val widest = words.maxOfOrNull { paint.measureText(it) + dp(24) } ?: dp(72).toFloat()
        val columns = (resources.displayMetrics.widthPixels / widest).toInt().coerceIn(1, 4)
        val rows = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        for (group in groups) for (chunk in group.chunked(columns)) {
            rows.addView(LinearLayout(context).apply {
                repeat(columns) { i ->
                    val word = chunk.getOrNull(i)
                    val isPlus = chunk.size > i && word == null
                    addView(TextView(context).apply {
                        text = word
                        textSize = 17f
                        gravity = Gravity.CENTER
                        setTextColor(colours.plateText)
                        if (word != null && khmerTypeface != null && word.any { it in '\u1780'..'\u17FF' }) typeface = khmerTypeface
                        if (word != null) setOnClickListener { it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); onPick(word) }
                        if (isPlus) {
                            text = "+"
                            textSize = 26f
                            contentDescription = t("Type the Khmer word")
                            setOnClickListener { it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); onTeach?.invoke() }
                        }
                    }, LinearLayout.LayoutParams(0, dp(48), 1f))
                }
            })
        }
        addView(rows)
    }
}
