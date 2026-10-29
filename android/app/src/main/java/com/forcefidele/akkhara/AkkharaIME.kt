package com.forcefidele.akkhara

import android.inputmethodservice.InputMethodService
import android.os.SystemClock
import android.text.InputType
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import org.json.JSONObject
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit

/**
 * The keyboard: the Android counterpart of KeyboardViewController. It owns
 * the text field and the keys; the engine (Engine.swift) decides the
 * suggestions, corrections and learning, as it does on iOS.
 */
class AkkharaIME : InputMethodService(), KeyboardView.Listener {
    private data class Fix(val word: String, val correction: String)
    private data class Pending(val word: String, val correction: String, val before: String)
    private class Inflight(val before: String, val result: Future<JSONObject>)

    private lateinit var keyboard: KeyboardView
    private lateinit var bar: SuggestionBar
    private lateinit var keysArea: FrameLayout
    private var emoji: EmojiPanel? = null

    private var language = "khmer"
    private var page = "normal"
    private var gridKey = ""
    private var capsLocked = false
    private var lastShiftTap = 0L
    private var typedOnSymbolPage = false

    // The field.
    private var correctable = true
    private var learns = true
    private var showsSuggestions = true

    // Suggestions and corrections, as KeyboardViewController keeps them.
    private var generation = 0L
    private var inflight: Inflight? = null
    private var areNextWords = false
    private var pending: Pending? = null
    /** Backspace after an auto-correction offers the word as typed. */
    private var revertOffer: Fix? = null
    /** The word put back over its correction, kept if typing goes on past it. */
    private var reverted: Pair<String, String>? = null
    /** The last as-you-type Khmer fix. */
    private var settledRevert: Fix? = null
    private var lastApplied: String? = null
    private var pickedInRun = mutableListOf<String>()
    private var endsInPickSpace = false

    override fun onCreateInputView(): View {
        keyboard = KeyboardView(this, this)
        bar = SuggestionBar(this, ::pick)
        keysArea = FrameLayout(this).apply { addView(keyboard) }
        language = Settings.prefs(this).getString(Settings.LANGUAGE, "khmer")!!
        gridKey = ""
        // The navigation bar under the keys takes their background.
        @Suppress("DEPRECATION")
        window.window?.navigationBarColor = KeyColours(this).plate
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            // Key previews and hold popups rise over the bar.
            clipChildren = false
            addView(bar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(keysArea)
        }
    }

    override fun onStartInputView(info: EditorInfo, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        val type = info.inputType
        val variation = type and InputType.TYPE_MASK_VARIATION
        val isText = type and InputType.TYPE_MASK_CLASS == InputType.TYPE_CLASS_TEXT
        val isPrivate = variation in setOf(
            InputType.TYPE_TEXT_VARIATION_PASSWORD, InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
            InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD,
        )
        val isAddress = variation in setOf(
            InputType.TYPE_TEXT_VARIATION_URI, InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS,
            InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS, InputType.TYPE_TEXT_VARIATION_FILTER,
        )
        showsSuggestions = isText && !isPrivate
        correctable = showsSuggestions && !isAddress && type and InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS == 0
        learns = correctable && Settings.flag(this, Settings.WORD_LEARNING) &&
            info.imeOptions and EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING == 0
        keyboard.subscriptFlicks = Settings.flag(this, Settings.SUBSCRIPT_FLICKS)
        capsLocked = false
        typedOnSymbolPage = false
        page = if (isText || type == 0) "normal" else "number"
        resetCorrections()
        closeEmoji()
        bar.set(emptyList())
        Engine.start(this) {
            Engine.configure(Settings.json(this))
            reloadGrid()
            updateShift()
            updateSuggestions()
        }
        // The keys show while the dictionary unpacks on first launch.
        if (!Engine.isReady) reloadGrid()
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        super.onFinishInputView(finishingInput)
        if (Engine.isReady) Engine.call("save")
    }

    private fun resetCorrections() {
        pending = null; revertOffer = null; reverted = null; settledRevert = null
        lastApplied = null; pickedInRun.clear(); endsInPickSpace = false; areNextWords = false
    }

    // The cursor moved under the keyboard (a tap in the text, or the app):
    // the bar follows. The keyboard's own edits already refreshed it.
    private var requested = ""

    override fun onUpdateSelection(oldSelStart: Int, oldSelEnd: Int, newSelStart: Int, newSelEnd: Int,
                                   candidatesStart: Int, candidatesEnd: Int) {
        super.onUpdateSelection(oldSelStart, oldSelEnd, newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        if (!::keyboard.isInitialized || !Engine.isReady) return
        if (before() != requested) {
            revertOffer = null
            updateShift()
            updateSuggestions()
        }
    }

    // MARK: - The text field

    private fun before(): String {
        val text = currentInputConnection?.getTextBeforeCursor(200, 0)?.toString() ?: return ""
        // A cut through an emoji leaves half a surrogate pair.
        return if (text.isNotEmpty() && Character.isLowSurrogate(text[0])) text.substring(1) else text
    }

    private fun after(count: Int = 1) = currentInputConnection?.getTextAfterCursor(count, 0)?.toString() ?: ""

    private fun replaceBeforeCursor(scalars: Int, with: String) {
        val ic = currentInputConnection ?: return
        ic.beginBatchEdit()
        if (scalars > 0) ic.deleteSurroundingTextInCodePoints(scalars, 0)
        ic.commitText(with, 1)
        ic.endBatchEdit()
    }

    private fun insert(text: String) {
        currentInputConnection?.commitText(text, 1)
    }

    // MARK: - Keys

    override fun onKey(key: KeyModel) {
        when (key.action) {
            "character" -> type(key.text ?: return)
            "space" -> space()
            "enter" -> enter()
            "backspace" -> backspace()
            "shift", "unshift" -> {
                val now = SystemClock.uptimeMillis()
                if (capsLocked) {
                    capsLocked = false; page = "normal"; lastShiftTap = 0
                } else if (now - lastShiftTap < 350) {
                    capsLocked = true; page = "shift"; lastShiftTap = 0
                } else {
                    page = if (key.action == "shift") "shift" else "normal"; lastShiftTap = now
                }
                reloadGrid()
            }
            "symbols", "symbolsUnshift" -> { page = "symbol"; reloadGrid() }
            "symbolsShift" -> { page = "symbolShift"; reloadGrid() }
            "numberShift" -> { page = "number"; reloadGrid() }
            "alphabet" -> { page = "normal"; reloadGrid(); updateShift() }
            "modeChange" -> {
                language = if (language == "khmer") "english" else "khmer"
                Settings.prefs(this).edit().putString(Settings.LANGUAGE, language).apply()
                page = "normal"
                reloadGrid()
                updateShift()
                updateSuggestions()
            }
            "emoji" -> showEmoji()
        }
    }

    /** A flick or a pick from a key's hold popup. */
    override fun onText(text: String) = type(text)

    override fun onLongPress(key: KeyModel): Boolean {
        if (key.action != "modeChange" && key.action != "emoji") return false
        (getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager).showInputMethodPicker()
        return true
    }

    override fun onCursorDrag(steps: Int) {
        val code = if (steps < 0) KeyEvent.KEYCODE_DPAD_LEFT else KeyEvent.KEYCODE_DPAD_RIGHT
        repeat(kotlin.math.abs(steps)) { sendDownUpKeyEvents(code) }
    }

    /** What every typing key does first (handle(action:)'s preamble). */
    private fun startTyping(before: String) {
        endsInPickSpace = false
        revertOffer = null
        // Going on past a word put back over its correction keeps it.
        reverted?.let { (text, word) -> if (before == text && Engine.isReady) Engine.call("keep", "word" to word) }
        reverted = null
    }

    private fun type(text: String) {
        if (emoji != null) closeEmoji()
        val before = before()
        val pickSpace = endsInPickSpace
        startTyping(before)
        if (Engine.isReady) {
            val shortcut = Engine.call("shortcut", "text" to text, "before" to before, "language" to language)
            if (shortcut.has("with")) {
                pending = null
                replaceBeforeCursor(shortcut.getInt("replacing"), shortcut.getString("with"))
                return typed(text)
            }
        }
        if (text in TRIGGERS) {
            // Punctuation goes against the word a picked word's space follows.
            if (pickSpace && before.endsWith(" ") && Settings.flag(this, Settings.AUTO_CORRECTION)) currentInputConnection?.deleteSurroundingText(1, 0)
            settledRevert = null
            val finishing = lastIsWordLetter(before)
            applyAutocorrection(text)
            learnFinishedRun(finishing)
        } else {
            val finishing = text.all { isBoundary(it.code) } && lastIsWordLetter(before)
            insert(text)
            if (finishing) learnFinishedRun(true) else scheduleSettledAutocorrection()
        }
        typed(text)
    }

    private fun typed(text: String) {
        if (language == "english" && (page == "symbol" || page == "symbolShift")) {
            typedOnSymbolPage = true
            // An apostrophe goes straight back to the letters (don't).
            if (text == "'") { page = "normal"; reloadGrid() }
        }
        updateShift()
        updateSuggestions()
    }

    private fun space() {
        if (emoji != null) closeEmoji()
        val before = before()
        startTyping(before)
        settledRevert = null
        val finishing = lastIsWordLetter(before)
        val shortcut = if (Engine.isReady) Engine.call("shortcut", "text" to " ", "before" to before, "language" to language) else JSONObject()
        if (shortcut.has("with")) {
            pending = null
            replaceBeforeCursor(shortcut.getInt("replacing"), shortcut.getString("with"))
            updateSuggestions()
        } else if (!applyAutocorrection(" ")) {
            updateSuggestions()
        }
        learnFinishedRun(finishing)
        if (typedOnSymbolPage) { typedOnSymbolPage = false; page = "normal"; reloadGrid() }
        updateShift()
    }

    private fun enter() {
        val before = before()
        startTyping(before)
        settledRevert = null
        pending = null
        val info = currentInputEditorInfo
        val action = info?.imeOptions?.and(EditorInfo.IME_MASK_ACTION) ?: EditorInfo.IME_ACTION_NONE
        val multiline = (info?.inputType ?: 0) and InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0
        val noAction = (info?.imeOptions ?: 0) and EditorInfo.IME_FLAG_NO_ENTER_ACTION != 0
        // Learned before a send or search clears the field.
        learnFinished(before + "\n", lastIsWordLetter(before))
        if (action != EditorInfo.IME_ACTION_NONE && action != EditorInfo.IME_ACTION_UNSPECIFIED && !multiline && !noAction) {
            currentInputConnection?.performEditorAction(action)
        } else {
            insert("\n")
        }
        updateShift()
        updateSuggestions()
    }

    private fun backspace() {
        if (emoji != null) closeEmoji()
        endsInPickSpace = false
        reverted = null
        val ic = currentInputConnection ?: return
        if (!ic.getSelectedText(0).isNullOrEmpty()) {
            ic.commitText("", 1)
        } else {
            val before = before()
            val last = if (before.isEmpty()) 0 else before.codePointBefore(before.length)
            when {
                // Emoji are sequences: the app's own delete takes the whole one.
                before.isEmpty() || isEmojiPart(last) -> sendDownUpKeyEvents(KeyEvent.KEYCODE_DEL)
                // A zero-width space is invisible: delete what it hides too.
                last == 0x200B -> ic.deleteSurroundingTextInCodePoints(2, 0)
                // One mark at a time, so a Khmer vowel can be retyped.
                else -> ic.deleteSurroundingTextInCodePoints(1, 0)
            }
        }
        updateShift()
        updateSuggestions()
    }

    private fun isEmojiPart(cp: Int) = cp >= 0x1F000 || cp in 0x2600..0x27BF || cp == 0xFE0F || cp == 0x200D

    // MARK: - Corrections

    /**
     * Type `suffix` (space or punctuation), first replacing the typed word
     * with its pending auto-correction, waiting for the lookup of exactly
     * this text if typing outran it. Returns true when the bar was refreshed.
     */
    private fun applyAutocorrection(suffix: String): Boolean {
        val before = before()
        var fix = pending
        pending = null
        revertOffer = null
        if (fix?.before != before) fix = awaitAutocorrection(before)
        if (fix == null || !Engine.isReady) { insert(suffix); return false }
        val result = Engine.call(
            "autocorrect", "before" to before, "pendingWord" to fix.word, "pendingCorrection" to fix.correction,
            "text" to suffix, "areNextWords" to areNextWords, "learns" to learns,
        )
        revertOffer = if (result.optBoolean("revertable")) Fix(fix.word, fix.correction) else null
        lastApplied = result.optString("applied")
        replaceBeforeCursor(result.getInt("replacing"), result.getString("insertion"))
        if (result.optBoolean("learnedKhmer")) pickedInRun += fix.correction
        val next = result.optJSONObject("next") ?: return false
        scheduleNextWords(next)
        return true
    }

    private fun awaitAutocorrection(before: String): Pending? {
        val lookup = inflight?.takeIf { it.before == before } ?: return null
        val result = try { lookup.result.get(600, TimeUnit.MILLISECONDS) } catch (e: Exception) { return null }
        val fix = result.optJSONObject("autocorrection") ?: return null
        return Pending(fix.getString("word"), fix.getString("correction"), before)
    }

    /** As you type, fix a Khmer typo the next word has settled. */
    private fun scheduleSettledAutocorrection() {
        if (!Engine.isReady || !correctable || !Settings.flag(this, Settings.AUTO_CORRECTION)) return
        if (after().firstOrNull()?.let { !it.isWhitespace() } == true) return
        val before = before()
        Engine.background.execute {
            val fix = Engine.call("settled", "before" to before)
            if (!fix.has("word")) return@execute
            Engine.main.post {
                // Typed on meanwhile: the next keystroke looks again.
                if (before() != before) return@post
                replaceBeforeCursor(fix.getString("word").codePointCount(0, fix.getString("word").length), fix.getString("correction"))
                settledRevert = Fix(fix.getString("word"), fix.getString("correction"))
                updateSuggestions()
            }
        }
    }

    // MARK: - Learning

    private fun lastIsWordLetter(before: String): Boolean =
        before.isNotEmpty() && !isBoundary(before.codePointBefore(before.length))

    /** Learn the Khmer run or Latin word a space, return or punctuation mark just ended. */
    private fun learnFinishedRun(finishing: Boolean) = learnFinished(before(), finishing)

    private fun learnFinished(text: String, finishing: Boolean) {
        val picked = pickedInRun.toList()
        if (finishing) pickedInRun.clear()
        if (!finishing || !learns || !Engine.isReady) return
        val head = text.trimEnd { isBoundary(it.code) }
        if (head.isEmpty()) return
        if (Character.UnicodeBlock.of(head.codePointBefore(head.length)) == Character.UnicodeBlock.KHMER) {
            Engine.call(JSONObject().put("op", "learnRun").put("before", text).put("picked", org.json.JSONArray(picked)))
        } else {
            Engine.call("learnLatinWord", "before" to text, "applied" to lastApplied)
        }
    }

    private fun isBoundary(cp: Int): Boolean = Character.isWhitespace(cp) || cp == 0x200B || when (Character.getType(cp)) {
        Character.CONNECTOR_PUNCTUATION.toInt(), Character.DASH_PUNCTUATION.toInt(), Character.START_PUNCTUATION.toInt(),
        Character.END_PUNCTUATION.toInt(), Character.INITIAL_QUOTE_PUNCTUATION.toInt(), Character.FINAL_QUOTE_PUNCTUATION.toInt(),
        Character.OTHER_PUNCTUATION.toInt(), Character.MATH_SYMBOL.toInt(), Character.CURRENCY_SYMBOL.toInt(),
        Character.MODIFIER_SYMBOL.toInt(), Character.OTHER_SYMBOL.toInt() -> true
        else -> false
    }

    // MARK: - Suggestions

    private fun suggestionFields(before: String) = JSONObject()
        .put("before", before).put("language", language)
        .put("revertWord", revertOffer?.word).put("revertCorrection", revertOffer?.correction)
        .put("settledWord", settledRevert?.word).put("settledCorrection", settledRevert?.correction)

    private fun updateSuggestions() {
        val before = before()
        requested = before
        if (!Engine.isReady || !showsSuggestions || emoji != null) return
        // The cursor inside a word: suggest, but correct nothing.
        val midWord = after().firstOrNull()?.let { !isBoundary(it.code) } == true && lastIsWordLetter(before)
        val gen = ++generation
        Engine.supersede(gen)
        val request = suggestionFields(before).put("op", "suggest").put("generation", gen).put("midWord", midWord)
            .put("correctable", correctable && Settings.flag(this, Settings.AUTO_CORRECTION))
        val result = Engine.background.submit<JSONObject> {
            Engine.call(request).also { result -> Engine.main.post { show(gen, before, result) } }
        }
        inflight = Inflight(before, result)
    }

    private fun show(gen: Long, before: String, result: JSONObject) {
        if (gen != generation || !result.optBoolean("current")) return
        areNextWords = result.optBoolean("nextWords")
        pending = result.optJSONObject("autocorrection")?.let { Pending(it.getString("word"), it.getString("correction"), before) }
        bar.set(result.optJSONArray("bar")?.strings().orEmpty(), result.optString("quote").ifEmpty { null },
                result.optString("highlight").ifEmpty { null })
    }

    /** Next-word predictions after a pick, from its words exactly. */
    private fun scheduleNextWords(next: JSONObject) {
        val gen = ++generation
        Engine.supersede(gen)
        requested = before()
        val request = JSONObject().put("op", "nextWords").put("prevOne", next.getString("prevOne"))
            .put("prevTwo", next.getString("prevTwo")).put("before", next.getString("sentence"))
        inflight = null
        Engine.background.execute {
            val words = Engine.call(request).optJSONArray("list")?.strings().orEmpty()
            Engine.main.post {
                if (gen != generation) return@post
                areNextWords = true
                pending = null
                bar.set(words)
            }
        }
    }

    private fun pick(word: String) {
        if (!Engine.isReady) return
        val ic = currentInputConnection ?: return
        val before = before()
        val request = suggestionFields(before).put("op", "pick").put("word", word).put("after", after())
            .put("areNextWords", areNextWords).put("learns", learns)
            .put("pendingWord", pending?.word).put("pendingCorrection", pending?.correction)
        val result = Engine.call(request)
        if (result.optBoolean("undid")) {
            replaceBeforeCursor(result.getInt("replacing"), result.getString("insertion"))
            settledRevert = null
            return updateSuggestions()
        }
        pending = null
        revertOffer = null
        // A pick for a word the cursor is inside replaces all of it.
        if (!areNextWords) {
            val tail = after(40).takeWhile { !isBoundary(it.code) }
            if (tail.isNotEmpty()) ic.deleteSurroundingText(0, tail.length)
        }
        replaceBeforeCursor(result.getInt("replacing"), result.getString("insertion"))
        if (result.optBoolean("learnedKhmer")) pickedInRun += word
        endsInPickSpace = result.optBoolean("spaced")
        if (result.optBoolean("reverted")) reverted = before() to word
        updateShift()
        result.optJSONObject("next")?.let(::scheduleNextWords) ?: updateSuggestions()
    }

    // MARK: - Pages

    private fun reloadGrid() {
        if (!::keyboard.isInitialized) return
        val before = if (language == "khmer" && page == "normal") before() else ""
        val reply = Engine.call("grid", "language" to language, "page" to page, "before" to before)
        val json = reply.optJSONArray("list")?.toString() ?: return
        keyboard.capsLocked = capsLocked
        keyboard.spaceLabel = if (language == "khmer") "ខ្មែរ" else "English"
        if (json == gridKey) return keyboard.invalidate()
        gridKey = json
        val rows = reply.getJSONArray("list")
        keyboard.setGrid(List(rows.length()) { r ->
            val row = rows.getJSONArray(r)
            List(row.length()) { KeyModel(row.getJSONObject(it)) }
        })
    }

    /**
     * SHIFT is one-shot, and turns itself on where the field capitalises
     * (English only); caps lock holds it. The Khmer diacritic key follows the
     * letter before the cursor.
     */
    private fun updateShift() {
        if (!::keyboard.isInitialized) return
        if (language == "khmer" && page == "normal") reloadGrid()
        if (capsLocked || (page != "normal" && page != "shift")) return
        val info = currentInputEditorInfo
        val wanted = language == "english" && Settings.flag(this, Settings.AUTO_CAPS) && info != null &&
            (currentInputConnection?.getCursorCapsMode(info.inputType) ?: 0) != 0
        val target = if (wanted) "shift" else "normal"
        if (target != page) { page = target; reloadGrid() }
    }

    // MARK: - Emoji

    private fun showEmoji() {
        if (!Engine.isReady) return
        val list = Engine.call("emoji").optJSONArray("list") ?: return
        val categories = List(list.length()) { i ->
            val category = list.getJSONObject(i)
            category.getString("name") to category.getJSONArray("emoji").strings()
        }.filter { it.second.isNotEmpty() }
        val panel = EmojiPanel(this, categories, onEmoji = { text ->
            startTyping(before())
            insert(text)
        }, onBackspace = { sendDownUpKeyEvents(KeyEvent.KEYCODE_DEL) }, onClose = { closeEmoji() })
        emoji = panel
        keysArea.addView(panel, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, keyboard.height))
        keyboard.visibility = View.INVISIBLE
        bar.set(emptyList())
    }

    private fun closeEmoji() {
        val panel = emoji ?: return
        emoji = null
        keysArea.removeView(panel)
        keyboard.visibility = View.VISIBLE
        updateShift()
        updateSuggestions()
    }

    companion object {
        /** Punctuation that ends a word and so, like space, applies auto-correction. */
        val TRIGGERS = setOf(".", ",", "?", "!", ";", ":", "។", "៕")
    }
}
