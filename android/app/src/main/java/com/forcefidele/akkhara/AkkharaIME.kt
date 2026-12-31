package com.forcefidele.akkhara

import android.content.ClipboardManager
import android.content.Intent
import android.inputmethodservice.InputMethodService
import android.os.SystemClock
import android.text.InputType
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.Toast
import android.widget.LinearLayout
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import kotlin.math.hypot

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
    private lateinit var inputArea: FrameLayout
    private lateinit var barRow: LinearLayout
    private lateinit var quick: QuickStrip
    private lateinit var searchStrip: EmojiSearchStrip
    private var emoji: EmojiPanel? = null
    private var clipboard: ClipboardPanel? = null
    private val spellChecker by lazy { SystemSpellChecker(this) }
    private var dictation: DictationPanel? = null
    /** The phrases of the dictation now in review, for donation; empty unless that is on. */
    private var reviewedPhrases = emptyList<HeardPhrase>()
    private var recorder: LiveDictationSession? = null
    private var dictationReview: DictationReview? = null

    /** Route all edits to the draft while reviewing; the host is untouched until Insert. */
    private fun inputConnection() = dictationReview?.connection ?: currentInputConnection

    private fun sendEditingKey(code: Int) {
        if (dictationReview == null) sendDownUpKeyEvents(code)
        else {
            inputConnection()?.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
            inputConnection()?.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
        }
    }
    private lateinit var mic: ImageView
    /** What an emoji search has typed so far; null when not searching. */
    private var emojiQuery: String? = null
    /** The word the last swipe committed, until the next key: backspace or a pick replaces it whole. */
    private var swipedWord: String? = null
    /** The last multi-finger swipe that was logged (SwipeLog) and the words it returned, to pair a picked runner-up with it. */
    private var loggedSwipe: Pair<String, List<String>>? = null

    /** The last swipe, kept just long enough for a tap where the finger lifted to pin the word's last letters ("guess" over "hues"). */
    private class SwipeRetry(
        val request: JSONObject, val end: FloatArray, var at: Long, var suffix: String = "",
        /** When the first finger landed, and every stroke so far (times from then), so a stroke soon after can join the word. */
        val startedMs: Long = 0, val strokes: JSONArray = JSONArray(),
    )
    private var swipeRetry: SwipeRetry? = null
    private var tapAt: FloatArray? = null
    /** A French accent key just typed, to merge into the next letter (´ e → é). */
    private var pendingDeadKey: String? = null
    /** The latest letter taps, for the touch model and the ranker's tap channel. */
    private val letterTaps = ArrayDeque<Pair<String, FloatArray>>()
    private var clipListener: ClipboardManager.OnPrimaryClipChangedListener? = null
    private var clipboardActive = false
    private var latestClips: List<ClipboardContent> = emptyList()
    /** A copy is offered beside the suggestions until it is pasted or two more words are typed. */
    private var inlinePasteDismissed = false
    private var inlineBaseWords = -1
    private var smartAllowed = true
    /** A password field: no mic. */
    private var isPrivate = false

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
    /// A number field: the bar offers only the results of sums.
    private var sumsOnly = false

    // Suggestions and corrections, as KeyboardViewController keeps them.
    private var generation = 0L
    private var inflight: Inflight? = null
    private var areNextWords = false
    private var pending: Pending? = null
    /** The words the bar shows, for logging where a roman word's Khmer ranked. */
    private var lastBar = emptyList<String>()

    /** "Record corrections" is on and this field is one the keyboard would correct (never a password, address or number). */
    private fun recordsCorrections() = correctable && Settings.flag(this, Settings.RECORD_CORRECTIONS)
    /** Backspace after an auto-correction offers the word as typed. */
    private var revertOffer: Fix? = null
    /** Every correction applied lately (correction to word as typed), so the cursor back on one offers the typed word again. */
    private val appliedHistory = LinkedHashMap<String, String>()
    /** Newest last; at most 64 (a few KB), the oldest drops, never all at once. */
    private fun rememberApplied(word: String, correction: String) {
        appliedHistory.remove(correction)
        appliedHistory[correction] = word
        if (appliedHistory.size > 64) appliedHistory.remove(appliedHistory.keys.first())
    }
    /** The latest correction, or an older one the cursor sits at the end of. */
    private fun revertFor(before: String): Fix? = revertOffer
        ?: appliedHistory.entries.lastOrNull { before.endsWith(it.key) }?.let { Fix(it.value, it.key) }
    /** The word put back over its correction, kept if typing goes on past it. */
    private var reverted: Pair<String, String>? = null
    /** The last as-you-type Khmer fix. */
    private var settledRevert: Fix? = null
    /** The text up to the last auto-correction, and the word it replaced. */
    private var lastApplied: String? = null
    private var lastAppliedWord: String? = null
    private var pickedInRun = mutableListOf<String>()
    private var endsInPickSpace = false

    /** The key colour the views were built with; a different one means rebuilding them. */
    private var builtColors: List<Int?> = emptyList()

    override fun onCreateInputView(): View {
        L10n.load(this)
        Dictation.loadLanguage(this)
        builtColors = Settings.looks(this)
        keyboard = KeyboardView(this, this)
        bar = SuggestionBar(this, onHold = { showWordMenu(it) },
            onMore = { extras -> presentWordMenu(extras.map { word -> word to { pick(word) } }) },
            onExpand = ::toggleMore, onTeach = ::startTeaching) { pick(it) }
        // The keys' previews and hold popups draw above the view's top edge.
        keysArea = FrameLayout(this).apply { clipChildren = false; addView(keyboard) }
        language = Settings.prefs(this).getString(Settings.LANGUAGE, "khmer")!!
        gridKey = ""
        val colours = KeyColours(this)
        val plate = colours.plate
        // The navigation bar under the keys takes their background.
        @Suppress("DEPRECATION")
        window.window?.navigationBarColor = colours.plateSolid
        val density = resources.displayMetrics.density
        // The logo opens quick settings, as on iOS.
        barRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(plate)
            addView(keyboardLogo(this@AkkharaIME, onTap = { showQuick(true) }, onDismiss = { requestHideSelf(0) }),
                LinearLayout.LayoutParams((48 * density).toInt(), (48 * density).toInt()))
            addView(bar, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            // The mic, at the end of the bar as on iOS.
            mic = ImageView(this@AkkharaIME).apply {
                setImageResource(R.drawable.ic_mic)
                setColorFilter(KeyColours(this@AkkharaIME).plateText)
                scaleType = ImageView.ScaleType.CENTER
                contentDescription = t("Dictation")
                setOnClickListener { it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); startDictation() }
            }
            addView(mic, LinearLayout.LayoutParams((48 * density).toInt(), (48 * density).toInt()))
        }
        quick = QuickStrip(this, onClose = { showQuick(false) }, onDismiss = { requestHideSelf(0) },
            onClipboard = ::showClipboard, onSettings = ::openApp, onColours = ::showColours,
            onChanged = { if (Engine.isReady) Engine.configure(Settings.json(this)); updateSuggestions() }).apply { visibility = View.GONE }
        searchStrip = EmojiSearchStrip(this, tones = { emojiCatalog.second[it].orEmpty() }, onEmoji = ::pickEmoji, onClose = ::closeSearch)
            .apply { visibility = View.GONE }
        val row = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, (48 * density).toInt())
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(plate)
            clipChildren = false
            addView(barRow, row)
            addView(quick, row)
            addView(searchStrip, row)
            addView(keysArea)
        }
        inputArea = FrameLayout(this).apply {
            setBackgroundColor(plate)
            // Android 16 can report the IME's dismiss/picker row as a caption bar,
            // separately from the navigation bar. Query both; their insets overlap
            // and must be combined by maximum (getInsets), rather than added.
            ViewCompat.setOnApplyWindowInsetsListener(this) { view, insets -> padForControls(view, insets); insets }
            // Some devices (Samsung) report the system buttons without dispatching insets
            // to the keyboard, so it stayed under them until a layout change (opening quick
            // settings). Re-check from the root insets before every frame. Never cancel the
            // frame: cancelling the window's first draw left the keyboard invisible.
            viewTreeObserver.addOnPreDrawListener { padForControls(this, null); true }
            // A view rebuilt after the window is up may miss the first dispatch.
            addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(v: View) { ViewCompat.requestApplyInsets(v) }
                override fun onViewDetachedFromWindow(v: View) {}
            })
            // Key previews and hold popups rise over the bar.
            clipChildren = false
            if (Settings.photoColor(this@AkkharaIME) != null) android.graphics.BitmapFactory.decodeFile(Settings.photoFile(this@AkkharaIME).path)?.let { bitmap ->
                addView(ImageView(this@AkkharaIME).apply { setImageBitmap(bitmap); scaleType = ImageView.ScaleType.CENTER_CROP },
                    FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            }
            if (Settings.photoColor(this@AkkharaIME) == null) KeyColours(this@AkkharaIME).gradient?.let { colors ->
                addView(View(this@AkkharaIME).apply {
                    background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM, colors)
                }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            }
            addView(content, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        // The window's root sees every insets change, even ones a parent of the input view consumes
        // before it reaches inputArea (the system buttons appearing after the first layout).
        window.window?.decorView?.let { decor ->
            ViewCompat.setOnApplyWindowInsetsListener(decor) { v, insets ->
                padForControls(inputArea, insets)
                ViewCompat.onApplyWindowInsets(v, insets)
            }
        }
        return inputArea
    }

    /** Pad the keyboard clear of the system buttons. Apps in immersive mode hide the bar, so the
     *  visible inset reads 0 while the buttons still appear over the keyboard; the ignoring-visibility
     *  insets and the root insets (a parent can consume what reaches the view) are read too. */
    private fun padForControls(view: View, insets: WindowInsetsCompat?) {
        val types = WindowInsetsCompat.Type.navigationBars() or WindowInsetsCompat.Type.captionBar()
        var controls = androidx.core.graphics.Insets.NONE
        for (source in listOfNotNull(insets, ViewCompat.getRootWindowInsets(view))) {
            controls = androidx.core.graphics.Insets.max(controls,
                androidx.core.graphics.Insets.max(source.getInsets(types), source.getInsetsIgnoringVisibility(types)))
        }
        if (view.paddingLeft != controls.left || view.paddingRight != controls.right || view.paddingBottom != controls.bottom)
            view.setPadding(controls.left, 0, controls.right, controls.bottom)
    }

    /** The system buttons can be reported only once the window is on screen; check again then. */
    override fun onWindowShown() {
        super.onWindowShown()
        if (!::inputArea.isInitialized) return
        padForControls(inputArea, null)
    }

    override fun onStartInputView(info: EditorInfo, restarting: Boolean) {
        CrashReports.mark(this, "Keyboard: starting input view")
        super.onStartInputView(info, restarting)
        if (Settings.looks(this) != builtColors) setInputView(onCreateInputView())
        clipboardActive = true
        keyboard.enterAction = enterAction(info)
        inputArea.post { ViewCompat.requestApplyInsets(inputArea) }
        val type = info.inputType
        val variation = type and InputType.TYPE_MASK_VARIATION
        val isText = type and InputType.TYPE_MASK_CLASS == InputType.TYPE_CLASS_TEXT
        isPrivate = (type and InputType.TYPE_MASK_CLASS == InputType.TYPE_CLASS_NUMBER &&
            variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD) || variation in setOf(
            InputType.TYPE_TEXT_VARIATION_PASSWORD, InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
            InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD,
        )
        val isAddress = variation in setOf(
            InputType.TYPE_TEXT_VARIATION_URI, InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS,
            InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS, InputType.TYPE_TEXT_VARIATION_FILTER,
        )
        showsSuggestions = isText && !isPrivate
        sumsOnly = type and InputType.TYPE_MASK_CLASS == InputType.TYPE_CLASS_NUMBER &&
            variation != InputType.TYPE_NUMBER_VARIATION_PASSWORD
        correctable = showsSuggestions && !isAddress && type and InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS == 0
        learns = correctable && Settings.flag(this, Settings.WORD_LEARNING) &&
            info.imeOptions and EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING == 0
        keyboard.subscriptFlicks = Settings.flag(this, Settings.SUBSCRIPT_FLICKS)
        keyboard.swipeEnabled = Settings.flag(this, Settings.SWIPE) && showsSuggestions
        keyboard.nintypeTouches = Settings.flag(this, Settings.NINTYPE_SWIPES) && Settings.flag(this, Settings.NINTYPE_TOUCHES)
        keyboard.colourfulTrail = Settings.flag(this, Settings.COLOURFUL_TRAIL)
        keyboard.holdDots = Settings.flag(this, Settings.HOLD_DOTS)
        keyboard.isHapticFeedbackEnabled = Settings.flag(this, Settings.KEY_VIBRATION)
        keyboard.keySound = Settings.flag(this, Settings.KEY_SOUND)
        smartAllowed = showsSuggestions && !isAddress
        KhmerFonts.current(this).let { keyboard.khmerTypeface = it; bar.khmerTypeface = it }
        letterTaps.clear()
        pendingDeadKey = null
        swipedWord = null
        capsLocked = false
        typedOnSymbolPage = false
        page = if (isText || type == 0) "normal" else "number"
        resetCorrections()
        closeEmoji()
        closeClipboard()
        closeSearch()
        closeDictation()
        showQuick(false)
        mic.visibility = if (Settings.flag(this, Settings.DICTATION) && !isPrivate) View.VISIBLE else View.GONE
        Dictation.loadLanguage(this)
        bar.set(emptyList())
        Engine.start(this) {
            Engine.configure(Settings.json(this))
            SystemLexicon.send(this)
            Diagnostics.applyTiming(this)
            if (keyboard.swipeEnabled) Engine.call("swipeBuild")
            loadTouchShifts()
            watchClipboard()
            reloadGrid()
            updateShift()
            updateSuggestions()
        }
        // The keys show while the dictionary unpacks on first launch.
        if (!Engine.isReady) reloadGrid()
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        CrashReports.mark(this, "Keyboard: finishing input view (framework)")
        super.onFinishInputView(finishingInput)
        dragDeleted = null
        leaveTeaching()
        CrashReports.mark(this, "Keyboard: stopping dictation")
        closeDictation()
        stopWatchingClipboard()
        CrashReports.mark(this, "Keyboard: saving learned words")
        if (Engine.isReady) Engine.call("save")
        CrashReports.mark(this, "Keyboard: input view finished")
    }

    private fun resetCorrections() {
        pending = null; revertOffer = null; reverted = null; settledRevert = null; appliedHistory.clear()
        lastApplied = null; lastAppliedWord = null; pickedInRun.clear(); endsInPickSpace = false; areNextWords = false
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
        val text = inputConnection()?.getTextBeforeCursor(200, 0)?.toString() ?: return ""
        // A cut through an emoji leaves half a surrogate pair.
        return if (text.isNotEmpty() && Character.isLowSurrogate(text[0])) text.substring(1) else text
    }

    private fun after(count: Int = 1) = inputConnection()?.getTextAfterCursor(count, 0)?.toString() ?: ""

    private fun replaceBeforeCursor(scalars: Int, with: String) {
        val ic = inputConnection() ?: return
        ic.beginBatchEdit()
        if (scalars > 0) ic.deleteSurroundingTextInCodePoints(scalars, 0)
        ic.commitText(with, 1)
        ic.endBatchEdit()
    }

    private fun insert(text: String) {
        inputConnection()?.commitText(text, 1)
    }

    // MARK: - Keys

    override fun onKey(key: KeyModel) {
        if (handleTeaching(key.action)) return
        if (key.action == "character" && swipeSuffix(key)) return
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
            "emoji" -> { closeSearch(); closeClipboard(); showEmoji() }
            "dismissKeyboard" -> requestHideSelf(0)
            "toggleSplit" -> {
                val prefs = Settings.prefs(this)
                prefs.edit().putBoolean(Settings.SPLIT_KEYBOARD, !prefs.getBoolean(Settings.SPLIT_KEYBOARD, false)).apply()
                reloadGrid()
            }
        }
    }

    /** A flick or a pick from a key's hold popup. */
    override fun onText(text: String) = type(text)

    override fun onLongPress(key: KeyModel): Boolean {
        if (key.action != "modeChange" && key.action != "emoji" && key.action != "space") return false
        (getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager).showInputMethodPicker()
        return true
    }

    override fun onCursorDrag(steps: Int) {
        val code = if (steps < 0) KeyEvent.KEYCODE_DPAD_LEFT else KeyEvent.KEYCODE_DPAD_RIGHT
        repeat(kotlin.math.abs(steps)) { sendEditingKey(code) }
    }

    private var dragDeleted: MutableList<String>? = null
    private var dragDeletesWords = false

    override fun onBeginDragDelete(): Boolean {
        if (!Engine.isReady) return false
        if (emojiQuery == null && !inputConnection()?.getSelectedText(0).isNullOrEmpty()) return false
        dragDeleted = mutableListOf()
        dragDeletesWords = Settings.flag(this, Settings.DRAG_DELETE_BY_WORD)
        if (emojiQuery == null) resetCorrections()
        return true
    }

    private fun dragDeleteChunk(text: String): String =
        Engine.call("dragDeleteChunk", "before" to text, "byWord" to dragDeletesWords).optString("text")

    override fun onDragDelete(characters: Int) {
        val deleted = dragDeleted ?: return
        val searchQuery = emojiQuery
        if (searchQuery != null) {
            var query: String = searchQuery
            while (deleted.size < characters) {
                val chunk = dragDeleteChunk(query)
                if (chunk.isEmpty()) break
                query = query.dropLast(chunk.length)
                deleted += chunk
            }
            while (deleted.size > characters) query += deleted.removeAt(deleted.lastIndex)
            if (query != searchQuery) {
                emojiQuery = query
                refreshSearch()
            }
            return
        }
        val ic = inputConnection() ?: return
        ic.beginBatchEdit()
        try {
            while (deleted.size < characters) {
                val chunk = dragDeleteChunk(before())
                if (chunk.isEmpty() || !ic.deleteSurroundingText(chunk.length, 0)) break
                deleted += chunk
            }
            while (deleted.size > characters) ic.commitText(deleted.removeAt(deleted.lastIndex), 1)
        } finally { ic.endBatchEdit() }
    }

    override fun onEndDragDelete() {
        if (dragDeleted == null) return
        dragDeleted = null
        if (emojiQuery != null) return
        updateShift()
        updateSuggestions()
    }

    /** What every typing key does first (handle(action:)'s preamble). */
    private var morePanel: MorePanel? = null

    /** The chevron: the candidates the bar had no slot for, as a grid over the keys. */
    private fun toggleMore() {
        if (morePanel != null) return closeMore()
        val words = bar.extraWords
        if (words.isEmpty()) return
        showQuick(false); closeEmoji(); closeClipboard()
        val panel = MorePanel(this, words, bar.khmerTypeface, onTeach = if (bar.canTeach) ({ closeMore(); startTeaching() }) else null) { word -> closeMore(); pick(word) }
        morePanel = panel
        bar.expanded = true
        keysArea.addView(panel, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, keyboard.height))
        keyboard.visibility = View.INVISIBLE
    }

    private fun closeMore() {
        val panel = morePanel ?: return
        morePanel = null
        bar.expanded = false
        keysArea.removeView(panel)
        keyboard.visibility = View.VISIBLE
    }

    private fun startTyping(before: String) {
        closeMore()
        showQuick(false)   // typing brings back the suggestion bar
        endsInPickSpace = false
        swipedWord = null
        revertOffer = null
        // Going on past a word put back over its correction keeps it.
        reverted?.let { (text, word) -> if (before == text && Engine.isReady) Engine.call("keep", "word" to word) }
        reverted = null
    }

    private fun type(text: String) {
        teaching?.let { teach ->
            teach.khmer += text
            if (page == "shift" && !capsLocked) { page = "normal"; reloadGrid() }
            return showTeaching()
        }
        emojiQuery?.let { query ->
            emojiQuery = query + text
            refreshSearch()
            if (page == "shift" && !capsLocked) { page = "normal"; reloadGrid() }
            return
        }
        if (emoji != null) closeEmoji()
        if (clipboard != null) closeClipboard()
        val before = before()
        val pickSpace = endsInPickSpace
        startTyping(before)
        val deadKey = pendingDeadKey
        pendingDeadKey = null
        if (Engine.isReady) {
            val shortcut = Engine.call("shortcut", "text" to text, "before" to before, "language" to language,
                "deadKey" to deadKey, "smart" to (smartAllowed && Settings.flag(this, Settings.SMART_PUNCTUATION)))
            if (shortcut.has("with")) {
                pending = null
                replaceBeforeCursor(shortcut.getInt("replacing"), shortcut.getString("with"))
                return typed(text)
            }
        }
        if (language == "english" && (page == "normal" || page == "shift") && text in DEAD_KEYS) pendingDeadKey = text
        if (text in TRIGGERS) {
            // Punctuation goes against the word a picked word's space follows.
            if (pickSpace && before.endsWith(" ") && Settings.flag(this, Settings.AUTO_CORRECTION)) inputConnection()?.deleteSurroundingText(1, 0)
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
        emojiQuery?.let { emojiQuery = "$it "; refreshSearch(); return }
        if (emoji != null) closeEmoji()
        if (clipboard != null) closeClipboard()
        val before = before()
        startTyping(before)
        pendingDeadKey = null
        settledRevert = null
        val finishing = lastIsWordLetter(before)
        val periodShortcut = Settings.flag(this, if (language == "english") Settings.PERIOD_SHORTCUT else Settings.KHAN_SHORTCUT)
        val shortcut = if (Engine.isReady) Engine.call("shortcut", "text" to " ", "before" to before, "language" to language,
            "periodShortcut" to periodShortcut) else JSONObject()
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

    /** The editor's Enter action, or NONE when Enter should type a newline (as AOSP's LatinIME decides). */
    private fun enterAction(info: EditorInfo?): Int {
        val options = info?.imeOptions ?: return EditorInfo.IME_ACTION_NONE
        if (options and EditorInfo.IME_FLAG_NO_ENTER_ACTION != 0) return EditorInfo.IME_ACTION_NONE
        val action = options and EditorInfo.IME_MASK_ACTION
        return if (action == EditorInfo.IME_ACTION_UNSPECIFIED) EditorInfo.IME_ACTION_NONE else action
    }

    private fun enter() {
        if (emojiQuery != null) return closeSearch()
        if (dictationReview != null) {
            insert("\n")
            updateSuggestions()
            return
        }
        pendingDeadKey = null
        val before = before()
        startTyping(before)
        settledRevert = null
        pending = null
        val action = enterAction(currentInputEditorInfo)
        // Learned before a send or search clears the field.
        learnFinished(before + "\n", lastIsWordLetter(before))
        if (action != EditorInfo.IME_ACTION_NONE) {
            inputConnection()?.performEditorAction(action)
        } else {
            insert("\n")
        }
        updateShift()
        updateSuggestions()
    }

    private fun backspace() {
        emojiQuery?.let { query ->
            emojiQuery = if (query.isEmpty()) "" else query.substring(0, query.offsetByCodePoints(query.length, -1))
            return refreshSearch()
        }
        if (emoji != null) closeEmoji()
        endsInPickSpace = false
        reverted = null
        pendingDeadKey = null
        letterTaps.removeLastOrNull()
        val ic = inputConnection() ?: return
        // Backspace after a swipe takes the whole word, as it came.
        swipedWord?.let { word ->
            swipedWord = null
            val before = before()
            val length = if (before.endsWith("$word ")) word.length + 1 else if (before.endsWith(word)) word.length else 0
            if (length > 0) {
                ic.deleteSurroundingText(length, 0)
                updateShift()
                return updateSuggestions()
            }
        }
        if (!ic.getSelectedText(0).isNullOrEmpty()) {
            ic.commitText("", 1)
        } else {
            val before = before()
            val last = if (before.isEmpty()) 0 else before.codePointBefore(before.length)
            when {
                // Emoji are sequences: the app's own delete takes the whole one.
                before.isEmpty() || isEmojiPart(last) -> sendEditingKey(KeyEvent.KEYCODE_DEL)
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
            "log" to recordsCorrections().takeIf { it }, "offered" to if (recordsCorrections()) JSONArray(lastBar) else null,
        )
        revertOffer = if (result.optBoolean("revertable")) Fix(fix.word, fix.correction) else null
        revertOffer?.let {
            rememberApplied(it.word, it.correction)
        }
        lastApplied = result.optString("applied")
        lastAppliedWord = fix.word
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
        val draft = dictationReview
        Engine.background.execute {
            val fix = Engine.call("settled", "before" to before)
            if (!fix.has("word")) return@execute
            Engine.main.post {
                // Typed on meanwhile: the next keystroke looks again.
                if (dictationReview !== draft || before() != before) return@post
                replaceBeforeCursor(fix.getString("word").codePointCount(0, fix.getString("word").length), fix.getString("correction"))
                settledRevert = Fix(fix.getString("word"), fix.getString("correction"))
                if (fix.getString("word") != fix.getString("correction")) rememberApplied(fix.getString("word"), fix.getString("correction"))
                if (recordsCorrections()) Engine.call(JSONObject().put("op", "logCorrection").put("kind", "applied").put("log", true)
                    .put("typed", fix.getString("word")).put("correction", fix.getString("correction")).put("before", before).put("asYouType", true))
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
        val learned = if (Character.UnicodeBlock.of(head.codePointBefore(head.length)) == Character.UnicodeBlock.KHMER) {
            Engine.call(JSONObject().put("op", "learnRun").put("before", text).put("picked", JSONArray(picked)))
        } else {
            Engine.call("learnLatinWord", "before" to text, "applied" to lastApplied)
        }
        learnTouches(learned.optString("letters"))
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
        .put("revertWord", revertFor(before)?.word).put("revertCorrection", revertFor(before)?.correction)
        .put("settledWord", settledRevert?.word).put("settledCorrection", settledRevert?.correction)

    private fun updateSuggestions() {
        val before = before()
        requested = before
        refreshPasteOffer(before)
        if (!Engine.isReady || !(showsSuggestions || sumsOnly) || emoji != null || teaching != null) return
        // The cursor inside a word: suggest, but correct nothing.
        val midWord = after().firstOrNull()?.let { !isBoundary(it.code) } == true && lastIsWordLetter(before)
        val gen = ++generation
        Engine.supersede(gen)
        val correcting = correctable && Settings.flag(this, Settings.AUTO_CORRECTION)
        prefetchLetterCounts(before, correcting)
        val request = suggestionFields(before).put("op", "suggest").put("generation", gen).put("midWord", midWord)
            .put("correctable", correcting).put("sumsOnly", sumsOnly)
            // The word before as typed, before its auto-correction: th, made the, still joins is.
            .put("applied", lastApplied).put("appliedWord", lastAppliedWord)
        // Where the letters of an English word were tapped, for the ranker's tap channel.
        if (language == "english") putTaps(request, before.takeLastWhile { it.isLetter() })
        val result = Engine.background.submit<JSONObject> {
            Engine.call(request).also { result -> Engine.main.post { show(gen, before, result) } }
        }
        inflight = Inflight(before, result)
    }

    private fun show(gen: Long, before: String, result: JSONObject) {
        if (gen != generation || !result.optBoolean("current") || teaching != null) return
        areNextWords = result.optBoolean("nextWords")
        pending = result.optJSONObject("autocorrection")?.let { Pending(it.getString("word"), it.getString("correction"), before) }
        val words = result.optJSONArray("bar")?.strings().orEmpty()
        lastBar = words
        val quote = result.optString("quote").ifEmpty { null }
        val highlight = result.optString("highlight").ifEmpty { null }
        val typed = result.optString("typed")
        // A roman word can be taught even when Khmer is on offer: the one wanted may not be among the candidates.
        val canTeach = !areNextWords && typed.length >= 2 && typed.all { (it.code < 128 && it.isLetter()) || it == '\'' || it == '’' }
            && language == "english" && Settings.flag(this, Settings.ROMAN_CORRECTION) && Settings.flag(this, Settings.WORD_LEARNING)
            && correctable && emoji == null
        bar.set(words, quote, highlight, canTeach)
        if (canTeach) showTeachHintOnce()
        // The system spell checker adds its guesses for a misspelt English word, as UITextChecker does on iOS.
        // Only in a field the keyboard would correct anyway (never a password, address or number): the word goes to the checker's app.
        if (Settings.flag(this, Settings.SYSTEM_SPELLING) && language == "english" && !areNextWords &&
            currentInputEditorInfo?.imeOptions?.and(EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING) == 0 &&
            correctable && typed.length >= 2 && typed.all { it.isLetter() || it == '\'' }) {
            spellChecker.guesses(typed, java.util.Locale.ENGLISH) { guesses ->
                val extra = guesses.filter { it !in words }.take(3)
                if (gen == generation && extra.isNotEmpty()) bar.set(words + extra, quote, highlight, canTeach)
            }
        }
    }

    /** Next-word predictions after a pick, from its words exactly. */
    private fun scheduleNextWords(next: JSONObject) {
        val gen = ++generation
        Engine.supersede(gen)
        requested = before()
        refreshPasteOffer(requested)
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

    private fun pick(word: String, follow: Boolean = true, spaceAfter: Boolean = true) {
        teaching?.let { teach -> return if (word == teach.khmer) acceptTeaching() else endTeaching() }
        if (!Engine.isReady) return
        val ic = inputConnection() ?: return
        // A pick after a swipe replaces the swiped word.
        swipedWord?.let { swiped ->
            swipedWord = null
            loggedSwipe?.let { (id, words) ->
                Engine.background.execute { Engine.call(JSONObject().put("op", "logSwipePick").put("id", id).put("word", word).put("rank", words.indexOf(word))) }
            }
            loggedSwipe = null
            val text = before()
            val length = if (text.endsWith("$swiped ")) swiped.length + 1 else if (text.endsWith(swiped)) swiped.length else 0
            if (length > 0) { ic.deleteSurroundingText(length, 0); areNextWords = true; pending = null }
        }
        val before = before()
        val request = suggestionFields(before).put("op", "pick").put("word", word).put("after", after())
            .put("areNextWords", areNextWords).put("learns", learns).put("sumsOnly", sumsOnly)
            .put("pendingWord", pending?.word).put("pendingCorrection", pending?.correction)
        if (recordsCorrections()) request.put("log", true).put("offered", JSONArray(lastBar))
        val result = Engine.call(request)
        if (result.optBoolean("undid")) {
            revertFor(before())?.let { appliedHistory.remove(it.correction) }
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
        val spaced = result.optBoolean("spaced")
        if (spaced && !spaceAfter) ic.deleteSurroundingText(1, 0)
        if (result.optBoolean("learnedKhmer")) pickedInRun += word
        // A run of roman words picked as one: learned a word each.
        result.optJSONArray("picked")?.let { pickedInRun += it.strings() }
        endsInPickSpace = spaced && spaceAfter
        if (result.optBoolean("reverted")) reverted = before() to word
        updateShift()
        refreshPasteOffer(before())
        if (!follow) return
        result.optJSONObject("next")?.let(::scheduleNextWords) ?: updateSuggestions()
    }

    // MARK: - Teaching a roman word

    /** While the user types the Khmer for a roman word the bar had none for: the roman word stays in the field until accepted. */
    private class Teaching(val roman: String, var khmer: String = "")
    private var teaching: Teaching? = null
    /** Teaching switches to Khmer without saving it; the language to return to. */
    private var languageBeforeTeaching: String? = null

    private fun startTeaching() {
        val word = before().takeLastWhile { (it.code < 128 && it.isLetter()) || it == '\'' || it == '’' }
        if (teaching != null || emoji != null || word.isEmpty() || !Engine.isReady) return
        closeMore()
        teaching = Teaching(word.lowercase())
        languageBeforeTeaching = language
        language = "khmer"
        page = "normal"
        reloadGrid()
        showTeaching()
    }

    private fun showTeaching() {
        val teach = teaching ?: return
        if (teach.khmer.isEmpty()) bar.showMessage(t("Type the Khmer for “%s”").format(teach.roman)) { endTeaching() }
        // Like an auto-correction: the roman word to keep, then the Khmer to use.
        else bar.set(listOf(teach.roman, teach.khmer), quote = teach.roman, highlight = teach.khmer)
    }

    /** While teaching, Space or Return accepts the Khmer typed and Backspace on nothing cancels. Returns whether the key was taken. */
    private fun handleTeaching(action: String): Boolean {
        val teach = teaching ?: return false
        when (action) {
            "space", "enter" -> acceptTeaching()
            "backspace" -> {
                if (teach.khmer.isEmpty()) return true.also { endTeaching() }
                // One mark at a time, so a Khmer vowel can be retyped.
                teach.khmer = teach.khmer.substring(0, teach.khmer.offsetByCodePoints(teach.khmer.length, -1))
                showTeaching()
            }
            "modeChange" -> {
                language = if (language == "khmer") "english" else "khmer"
                page = "normal"
                reloadGrid()
            }
            "emoji" -> { endTeaching(); return false }
            else -> return false
        }
        return true
    }

    /** Replace the roman word with the Khmer typed for it, and remember the pair. */
    private fun acceptTeaching() {
        val teach = teaching ?: return
        leaveTeaching()
        val word = before().takeLastWhile { (it.code < 128 && it.isLetter()) || it == '\'' || it == '’' }
        if (teach.khmer.isEmpty() || word.lowercase() != teach.roman) return updateSuggestions()
        Engine.call("teach", "word" to teach.roman, "text" to teach.khmer).optJSONArray("list")?.let {
            Settings.prefs(this).edit().putString(Settings.CUSTOM_MAPPINGS, it.toString()).apply()
        }
        areNextWords = false
        pending = null
        pick(teach.khmer)
    }

    private fun endTeaching() {
        leaveTeaching()
        updateSuggestions()
    }

    private fun leaveTeaching() {
        teaching = null
        val back = languageBeforeTeaching ?: return
        languageBeforeTeaching = null
        language = back
        page = "normal"
        reloadGrid()
        updateShift()
    }

    private fun showTeachHintOnce() {
        val prefs = Settings.prefs(this)
        if (prefs.getBoolean("teach_hint_seen", false)) return
        prefs.edit().putBoolean("teach_hint_seen", true).apply()
        Toast.makeText(this, t("Not the word you want? Tap + to type the Khmer"), Toast.LENGTH_LONG).show()
    }

    // MARK: - Pages

    private fun reloadGrid() {
        if (!::keyboard.isInitialized) return
        val before = if (language == "khmer" && page == "normal") before() else ""
        val reply = Engine.call("grid", "language" to language, "page" to page, "before" to before,
            "tablet" to (resources.configuration.smallestScreenWidthDp >= 600),
            "split" to Settings.prefs(this).getBoolean(Settings.SPLIT_KEYBOARD, false))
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
            (inputConnection()?.getCursorCapsMode(info.inputType) ?: 0) != 0
        val target = if (wanted) "shift" else "normal"
        if (target != page) { page = target; reloadGrid() }
    }

    // MARK: - Emoji

    /** The engine's emoji by category, and the skin tones of those that have them. */
    private val emojiCatalog: Pair<List<Pair<String, List<String>>>, Map<String, List<String>>> by lazy {
        val list = Engine.call("emoji").optJSONArray("list") ?: JSONArray()
        val categories = List(list.length(), list::getJSONObject)
        categories.map { it.getString("name") to it.getJSONArray("emoji").strings() }.filter { it.second.isNotEmpty() } to
            categories.mapNotNull { it.optJSONObject("tones") }.flatMap { tones ->
                tones.keys().asSequence().map { it to tones.getJSONArray(it).strings() }
            }.toMap()
    }

    private fun pickEmoji(text: String) {
        EmojiMemory.picked(this, text)
        startTyping(before())
        insert(text)
    }

    private fun showEmoji() {
        if (!Engine.isReady) return
        val (categories, tones) = emojiCatalog
        val panel = EmojiPanel(this, categories, tones, onEmoji = ::pickEmoji, onBackspace = { sendEditingKey(KeyEvent.KEYCODE_DEL) }, onClose = { closeEmoji() }, onSearch = ::startSearch)
        emoji = panel
        keysArea.addView(panel, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, keyboard.height))
        keyboard.visibility = View.INVISIBLE
        bar.set(emptyList())
        refreshPasteOffer(before())
    }

    private fun closeEmoji() {
        val panel = emoji ?: return
        emoji = null
        keysArea.removeView(panel)
        keyboard.visibility = View.VISIBLE
        updateShift()
        updateSuggestions()
    }

    // MARK: - Word menu

    /** Holding a suggestion: its other cases (Latin words) and, for a word the keyboard learned, Forget. */
    private fun showWordMenu(word: String) {
        if (!Engine.isReady || word.isEmpty()) return
        val items = mutableListOf<Pair<String, () -> Unit>>()
        if (word.any { it.isLetter() } && word.all { it.code < 0x1780 || it.code > 0x17FF }) {
            listOf(
                "Capitalize" to word.replaceFirstChar { it.uppercase() },
                "ALL CAPS" to word.uppercase(),
                "lowercase" to word.lowercase(),
            ).filter { it.second != word }.forEach { (title, variant) -> items += t(title) to { pick(variant) } }
        }
        Engine.background.execute {
            val learned = Engine.call("isLearned", "word" to word).optBoolean("learned")
            Engine.main.post {
                if (learned) items += t("Forget") to {
                    Engine.background.execute {
                        Engine.call("removeLearned", "words" to JSONArray(listOf(word)))
                        Engine.main.post { updateSuggestions() }
                    }
                }
                if (items.isNotEmpty() && bar.isAttachedToWindow) presentWordMenu(items)
            }
        }
    }

    private fun presentWordMenu(items: List<Pair<String, () -> Unit>>) {
        val colours = KeyColours(this)
        val density = resources.displayMetrics.density
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = android.graphics.drawable.GradientDrawable().apply {
                setColor(colours.key); cornerRadius = 12 * density
            }
            setPadding(0, (6 * density).toInt(), 0, (6 * density).toInt())
        }
        val popup = android.widget.PopupWindow(column, ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, true)
        popup.elevation = 8 * density
        for ((title, action) in items) {
            column.addView(android.widget.TextView(this).apply {
                text = title
                textSize = 16f
                setTextColor(colours.text)
                setPadding((20 * density).toInt(), (10 * density).toInt(), (20 * density).toInt(), (10 * density).toInt())
                setOnClickListener { popup.dismiss(); action() }
            })
        }
        column.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
        popup.showAsDropDown(bar, (bar.width - column.measuredWidth) / 2, -bar.height - column.measuredHeight)
    }

    // MARK: - Swipes

    override fun onSwipe(path: List<FloatArray>, start: KeyModel, taps: List<FloatArray>, strokes: List<List<FloatArray>>, fingers: Int, turns: Boolean, touches: List<List<FloatArray>>) {
        // One finger through the space bar types a word per piece (Nintype's SpaceCompleter).
        val space = keyboard.spaceRect()
        if (strokes.isEmpty() && taps.isEmpty() && emojiQuery == null && space != null) {
            val split = splitAtSpace(path, space, keyboard.pitch() / 2)
            if (split != null) {
                if (split.first.isEmpty()) onKey(start)
                return swipeWords(split.first, 0, split.second, start, fingers, turns)
            }
        }
        decodeSwipe(path, start, taps, strokes, fingers, turns, touches = touches)
    }

    /** Each piece of a swipe cut at the space bar, in turn, a space between words. */
    private fun swipeWords(pieces: List<List<FloatArray>>, index: Int, endsOnSpace: Boolean, start: KeyModel, fingers: Int, turns: Boolean) {
        val spaceIfNeeded = { before().let { if (it.isNotEmpty() && !it.last().isWhitespace()) space() } }
        if (index >= pieces.size) { if (endsOnSpace) spaceIfNeeded(); return }
        if (index > 0) spaceIfNeeded()
        decodeSwipe(pieces[index], start, emptyList(), emptyList(), fingers, turns, first = index == 0) {
            swipeWords(pieces, index + 1, endsOnSpace, start, fingers, turns)
        }
    }

    /**
     * Decode one swipe. A [first] swipe may continue the word swiped just before (timed merge) and
     * types its start key when no word comes out. [then] runs on the main thread once the word is in.
     */
    private fun decodeSwipe(path: List<FloatArray>, start: KeyModel, taps: List<FloatArray>, strokes: List<List<FloatArray>>,
                            fingers: Int, turns: Boolean, first: Boolean = true, touches: List<List<FloatArray>> = emptyList(), then: (() -> Unit)? = null) {
        val swipable = teaching == null && (page == "normal" || (language == "english" && page == "shift"))
        if (!Engine.isReady || !swipable) { if (first) onKey(start); then?.invoke(); return }
        if (emoji != null) closeEmoji()
        val before = before()
        val draft = dictationReview
        // A swipe starting soon after another's lift continues its word (Nintype's timed merge):
        // "look" lifted, "ing" swiped, is "looking", not "look ing". The word so far is taken back out
        // and every stroke decoded together.
        val now = SystemClock.uptimeMillis()
        val startedMs = now - ((path.lastOrNull()?.get(2) ?: 0f) * 1000).toLong()
        val prior = swipeRetry
        val span = swipedWord?.let { w -> listOf("$w ", w).firstOrNull { before.endsWith(it) } }
        val pressedAt = touches.ifEmpty { strokes }.firstOrNull()?.firstOrNull() ?: path.first()
        val joins = first && prior != null && span != null && prior.strokes.length() > 0 &&
            continuesWord(startedMs - prior.at, pressedAt, prior.end)
        // The Nintype-style engine reads every touch as it was; the Current one the strokes and taps cut for it.
        val nintype = touches.isNotEmpty() && Settings.flag(this, Settings.NINTYPE_SWIPES)
        val strokesNow = if (nintype) touches else if (strokes.isNotEmpty()) strokes else listOf(path)
        val allStrokes = JSONArray()
        if (joins) {
            val shift = (startedMs - prior!!.startedMs) / 1000.0
            for (i in 0 until prior.strokes.length()) allStrokes.put(prior.strokes.getJSONArray(i))
            strokesNow.forEach { st -> allStrokes.put(JSONArray(st.map { p -> JSONArray(listOf(p[0].toDouble(), p[1].toDouble(), p[2] + shift)) })) }
        } else strokesNow.forEach { allStrokes.put(points(it)) }
        val dropped = if (joins) span!!.length else 0
        if (joins) noteMergeGap((startedMs - prior!!.at) / 1000.0)
        val request = JSONObject().put("op", "swipe").put("before", before.dropLast(dropped)).put("language", language).put("page", page)
            .put("capsLocked", capsLocked).put("points", points(path)).put("forced", points(taps)).put("centres", points(keyboard.keyCentres(aim = 0.5f)))
        // Fingers one after another keep a stroke each, with the taps as soft evidence.
        if (strokes.isNotEmpty() || joins || nintype) request.put("strokes", allStrokes)
        if (nintype) request.put("engine", "nintype")
            .put("mergeGap", getSharedPreferences("swipe", MODE_PRIVATE).getFloat("mergeGap", 0.25f).toDouble())
        // "Nintype touches" also decodes in Nintype's own units.
        if (nintype && keyboard.nintypeTouches) NinScale.of(resources.displayMetrics).let { (d, u) -> request.put("density", d).put("uiScale", u) }
        // More than one finger took part: the engine logs how it looked and was decoded (SwipeLog), for tuning.
        if (correctable && emoji == null && Settings.flag(this, Settings.RECORD_SWIPES))
            request.put("logSwipe", true).put("fingers", fingers).put("turns", turns).put("board", JSONArray(listOf(keyboard.width.toDouble(), keyboard.height.toDouble())))
        emojiQuery?.let { request.put("query", it) }
        val gen = ++generation
        Engine.supersede(gen)
        val began = SystemClock.uptimeMillis()
        val retry = SwipeRetry(JSONObject(request.toString()), path.last(), began, startedMs = startedMs, strokes = allStrokes)
        Engine.background.execute {
            val result = Engine.call(request)
            Diagnostics.swipe(this, "${path.size} points, ${SystemClock.uptimeMillis() - began} ms, ${result.optJSONArray("words")?.length() ?: 0} candidates")
            Engine.main.post {
                if (dictationReview === draft) swiped(result, start, before, retry, dropped, first)
                then?.invoke()
            }
        }
    }

    /** Commit a swipe's best word, the runners-up in the bar so one tap corrects it. */
    private fun swiped(result: JSONObject, start: KeyModel, before: String, retry: SwipeRetry, dropped: Int = 0, first: Boolean = true) {
        val words = result.optJSONArray("words")?.strings().orEmpty()
        val top = words.firstOrNull() ?: return if (first) onKey(start) else Unit
        emojiQuery?.let { emojiQuery = it + top; return refreshSearch() }
        if (before() != before) return
        if (dropped > 0) currentInputConnection?.deleteSurroundingText(dropped, 0)
        startTyping(before.dropLast(dropped))
        areNextWords = !result.optBoolean("continues")
        pending = null
        pick(top, follow = false, spaceAfter = Settings.flag(this, Settings.SWIPE_AUTOSPACE))
        swipedWord = top
        swipeRetry = retry
        loggedSwipe = result.optString("logId").takeIf { it.isNotEmpty() }?.let { it to words }
        generation++
        // The field's own update for this edit mustn't replace them with predictions.
        requested = before()
        bar.set(words.drop(1))
    }

    /**
     * A tap at the spot a swipe just ended adds to that word instead of starting a new one: the
     * decode is redone with the tapped letter as the word's last. True when the tap was consumed.
     */
    private fun swipeSuffix(key: KeyModel): Boolean {
        val retry = swipeRetry ?: return false
        val swiped = swipedWord ?: return false
        val tap = tapAt ?: return false
        val text = key.text ?: return false
        if (!Engine.isReady || text.codePointCount(0, text.length) != 1) return false
        if (!continuesWord(SystemClock.uptimeMillis() - retry.at, tap, retry.end)) return false
        if (hypot(tap[0] - retry.end[0], tap[1] - retry.end[1]) > SWIPE_TAP_REACH * keyboard.pitch()) return false
        val before = before()
        if (!before.endsWith("$swiped ") && !before.endsWith(swiped)) return false
        val request = JSONObject(retry.request.toString()).put("suffix", retry.suffix + text)
        val gen = ++generation
        Engine.supersede(gen)
        Engine.background.execute {
            val result = Engine.call(request)
            Engine.main.post {
                if (swipedWord != swiped || before() != before) return@post
                val words = result.optJSONArray("words")?.strings().orEmpty()
                val top = words.firstOrNull()
                if (top == null) {
                    // No word ends that way: it was an ordinary tap after all.
                    retry.at = 0
                    return@post onKey(key)
                }
                retry.suffix += text
                retry.at = SystemClock.uptimeMillis()
                pending = null
                pick(top, follow = false, spaceAfter = Settings.flag(this, Settings.SWIPE_AUTOSPACE))
                swipedWord = top
                generation++
                requested = before()
                bar.set(words.drop(1))
            }
        }
        return true
    }

    /**
     * A swipe cut where the finger dipped into the space bar, as SwipePath.splitAtSpace: the word-length
     * pieces and whether no word followed the last visit, or null when it never reached the bar.
     */
    private fun splitAtSpace(path: List<FloatArray>, space: android.graphics.RectF, minLength: Float): Pair<List<List<FloatArray>>, Boolean>? {
        val onSpace = { p: FloatArray -> p[0] >= space.left && p[0] <= space.right && p[1] >= space.top + 0.3f * space.height() }
        val pieces = mutableListOf<List<FloatArray>>()
        var current = mutableListOf<FloatArray>()
        var crossed = false
        var wordAfterSpace = false
        fun close() {
            val length = current.zipWithNext { a, b -> hypot(b[0] - a[0], b[1] - a[1]) }.sum()
            if (current.size > 1 && length >= minLength) { pieces.add(current); wordAfterSpace = crossed }
            current = mutableListOf()
        }
        for (p in path) {
            if (onSpace(p)) { close(); crossed = true; wordAfterSpace = false } else current.add(p)
        }
        close()
        return if (crossed) pieces to !wordAfterSpace else null
    }

    /**
     * Whether a press [pauseMs] after a swipe's lift, at [press] (the lift was at [lift]), still belongs to
     * its word: the user's typical pause before continuing a word + 0.25 s, at most 0.67 s, a little
     * longer near the lift spot, shorter just after a word split off early (SwipePath.continuesWord).
     */
    private fun continuesWord(pauseMs: Long, press: FloatArray, lift: FloatArray): Boolean {
        val gap = getSharedPreferences("swipe", MODE_PRIVATE).getFloat("mergeGap", 0.25f).toDouble()
        val letters = JSONArray(keyboard.letterCentres(drawn = true).values.map { JSONArray(listOf(it[0].toDouble(), it[1].toDouble())) })
        return Engine.call("continuesWord", "pause" to pauseMs / 1000.0, "mergeGap" to gap, "centres" to letters,
            "points" to JSONArray(listOf(press, lift).map { JSONArray(listOf(it[0].toDouble(), it[1].toDouble())) })).optBoolean("continues")
    }

    /** The user continued a word after pausing [gap] seconds (SwipePath.typicalGap). */
    private fun noteMergeGap(gap: Double) {
        val prefs = getSharedPreferences("swipe", MODE_PRIVATE)
        val typical = prefs.getFloat("mergeGap", 0.25f)
        prefs.edit().putFloat("mergeGap", typical + (maxOf(0.0, gap).toFloat() - typical) * 0.1f).apply()
    }

    /** Points as [x, y] or, for a swipe, [x, y, seconds]. */
    private fun points(list: List<FloatArray>) = JSONArray(list.map { p -> JSONArray(p.map { it.toDouble() }) })

    // MARK: - Touch model

    override fun onLetterTap(letter: String, x: Float, y: Float) {
        tapAt = floatArrayOf(x, y)
        letterTaps.addLast(letter to floatArrayOf(x, y))
        if (letterTaps.size > 64) repeat(32) { letterTaps.removeFirst() }
    }

    private fun codePoints(text: String) = text.lowercase().codePoints().toArray().map { String(Character.toChars(it)) }

    private fun centres(map: Map<String, FloatArray>) = JSONObject().apply {
        for ((letter, xy) in map) put(letter, JSONArray(listOf(xy[0].toDouble(), xy[1].toDouble())))
    }

    /** The taps behind `word` when the latest letter taps spell it (LatinRanker.Taps). */
    private fun putTaps(request: JSONObject, word: String) {
        val letters = codePoints(word)
        if (letters.isEmpty() || letterTaps.size < letters.size) return
        val recent = letterTaps.toList().takeLast(letters.size)
        if (recent.map { it.first } != letters) return
        request.put("points", points(recent.map { it.second })).put("letterCentres", centres(keyboard.letterCentres()))
            .put("pitch", keyboard.pitch().toDouble())
    }

    /** Teach the touch model the taps behind `spelled`, just committed as tapped. */
    private fun learnTouches(spelled: String) {
        val letters = codePoints(spelled)
        val count = minOf(letters.size, letterTaps.size)
        if (count == 0) return
        val recent = letterTaps.toList().takeLast(count)
        if (recent.map { it.first } != letters.takeLast(count)) return
        Engine.call(JSONObject().put("op", "learnTouches").put("letters", JSONArray(recent.map { it.first }))
            .put("points", points(recent.map { it.second })).put("letterCentres", centres(keyboard.letterCentres(drawn = true)))
            .put("pitch", keyboard.pitch().toDouble()))
        loadTouchShifts()
    }

    private fun loadTouchShifts() {
        val shifts = Engine.call("touchShifts")
        keyboard.touchShifts = shifts.keys().asSequence().associateWith { letter ->
            shifts.getJSONArray(letter).let { floatArrayOf(it.getDouble(0).toFloat(), it.getDouble(1).toFloat()) }
        }
    }

    /** KeyTargeting's odds for the next letter, ready by the next tap; a tap that beats them types as drawn. */
    private fun prefetchLetterCounts(before: String, correcting: Boolean) {
        keyboard.letterCounts = null
        if (!correcting || emojiQuery != null) return
        val language = language
        Engine.background.execute {
            val counts = Engine.call("letterCounts", "before" to before, "language" to language)
            val map = counts.keys().asSequence().associateWith { counts.getInt(it) }
            Engine.main.post { if (before() == before) keyboard.letterCounts = map }
        }
    }

    // MARK: - Emoji search

    private fun startSearch() {
        closeEmoji()
        dragDeleted = null
        emojiQuery = ""
        barRow.visibility = View.GONE
        quick.visibility = View.GONE
        searchStrip.visibility = View.VISIBLE
        refreshSearch()
    }

    private fun refreshSearch() {
        val query = emojiQuery ?: return
        val found = if (Engine.isReady) Engine.call("emojiSearch", "query" to query).optJSONArray("list")?.strings().orEmpty() else emptyList()
        searchStrip.show(query, found)
    }

    private fun closeSearch() {
        if (emojiQuery == null) return
        dragDeleted = null
        emojiQuery = null
        searchStrip.visibility = View.GONE
        barRow.visibility = View.VISIBLE
        updateSuggestions()
    }

    // MARK: - Quick settings and the clipboard

    private fun showQuick(on: Boolean) {
        if (!::quick.isInitialized) return
        if (on) quick.refresh()
        quick.visibility = if (on) View.VISIBLE else View.GONE
        barRow.visibility = if (on || emojiQuery != null) View.GONE else View.VISIBLE
    }

    private fun openApp(screen: String? = null) {
        showQuick(false)
        startActivity(Intent(this, SettingsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra(SettingsActivity.SCREEN, screen))
    }

    // MARK: - Dictation

    /** Listen in place of the keys; the app first, to allow the microphone or fetch the voice model. */
    private fun startDictation() {
        if (dictation != null || dictationReview != null) return
        val allowed = checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED
        if (!allowed || Dictation.installed(this) == null) return openApp("DICTATION")
        closeEmoji(); closeClipboard(); closeSearch(); showQuick(false)
        val panel = DictationPanel(this, onCancel = ::closeDictation, onDone = ::finishDictation,
            onLanguage = { Dictation.setLanguage(this, it); Dictation.preload(this) })
        liveInserted = ""
        liveStopped = false
        // Without typo review, each finished phrase goes into the field as it ends, not when dictation stops.
        val live = !dictationReviews()
        val listening = LiveDictationSession(this, { text -> panel.show(if (liveInserted.isNotEmpty() && text.startsWith(liveInserted)) text.removePrefix(liveInserted).trimStart().takeUnless { it == "។" } ?: "" else text) }, { level -> panel.level(level) }, {},
            DictationDonation.isOn(this) && Dictation.isKhmer, "keyboard", { if (live) insertFinishedPhrases(it.removeSuffix("។")) })
        if (!listening.start()) return openApp("DICTATION")
        dictation = panel
        recorder = listening
        keysArea.addView(panel, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, keyboard.height))
        keyboard.visibility = View.INVISIBLE
    }

    /** The typo review reads Khmer: English and French go straight in. */
    private fun dictationReviews() = Dictation.isKhmer && Settings.flag(this, Settings.DICTATION_TYPO_CORRECTION)

    /** Stop listening, then let the user correct the draft before inserting it. */
    private fun finishDictation() {
        val listening = recorder ?: return
        val panel = dictation ?: return
        recorder = null
        panel.writing()
        listening.finish { raw ->
            val heard = raw.copy(text = raw.text.removeSuffix("។"))   // no closing stop on a short phrase; double space types one
            // A cancelled recording or another host must never receive a late result.
            if (dictation !== panel) return@finish
            closeDictation()
            if (heard.text.isEmpty()) return@finish
            reviewedPhrases = listening.heardPhrases()
            if (dictationReviews()) showDictationReview(heard)
            else {
                val rest = if (heard.text.startsWith(liveInserted)) heard.text.removePrefix(liveInserted) else heard.text
                commitDictation(heard.text, heard.text, reviewedPhrases, rest)
                reviewedPhrases = emptyList()
            }
            liveInserted = ""
        }
    }

    /** The finished phrases already in the field while dictation goes on, and whether to stop adding them (the cursor moved). */
    private var liveInserted = ""
    private var liveStopped = false

    private fun insertFinishedPhrases(committed: String) {
        if (liveStopped || dictation == null || !committed.startsWith(liveInserted) || committed.length <= liveInserted.length) return
        if (liveInserted.isNotEmpty() && !before().endsWith(liveInserted.takeLast(8))) {
            liveStopped = true
            return Diagnostics.dictation(this, "keyboard", "cursor moved, live insert stopped")
        }
        val next = committed.removePrefix(liveInserted)
        liveInserted = committed
        typeDictated(next)
    }

    /** Type dictated text at the cursor, spaced from a word before it. */
    private fun typeDictated(text: String) {
        val before = before()
        startTyping(before)
        val spaced = before.isNotEmpty() && !before.last().isWhitespace() && before.last().code < 0x1780 && !text.first().isWhitespace()
        insert(if (spaced) " $text" else text)
    }

    /** The words of the dictation worth a second look: the engine reads the text against the model's unsure characters. */
    private fun doubtsIn(heard: Transcript): List<Doubt> {
        if (!Engine.isReady) return emptyList()
        return runCatching {
            val spots = JSONArray().apply { heard.unsure.forEach { put(JSONArray().put(it.location).put(it.length)) } }
            val evidence = if (Settings.flag(this, Settings.EXPERIMENTAL_DICTATION_SUGGESTIONS)) JSONArray(heard.reviewEvidence) else JSONArray()
            val found = Engine.call("doubtful", "text" to heard.text, "unsure" to spots, "reviewEvidence" to evidence).getJSONArray("doubts")
            List(found.length()) {
                val doubt = found.getJSONObject(it)
                val start = doubt.getInt("location")
                Doubt(start, start + doubt.getInt("length"), doubt.getJSONArray("alternatives").strings())
            }
        }.getOrDefault(emptyList())
    }

    /** Put dictated text into the field; phrases you fixed in review go to the voice model, if you've allowed that. */
    private fun commitDictation(edited: String, heard: String, phrases: List<HeardPhrase>, typed: String = edited) {
        Diagnostics.dictation(this, "keyboard", "inserted ${edited.length} characters (heard ${heard.length})")
        if (edited.isNotBlank()) {
            DictationDonation.donate(this, phrases, edited)
            if (typed.isNotEmpty()) typeDictated(typed)
        }
        updateShift()
        updateSuggestions()
    }

    /** Review first; reveal correction keys only when requested. */
    private fun showDictationReview(heard: Transcript) {
        val text = heard.text
        val phrases = reviewedPhrases
        val doubts = doubtsIn(heard)
        Diagnostics.dictation(this, "keyboard", "review: ${text.length} characters, ${heard.unsure.size} unsure, ${doubts.size} doubtful words")
        reviewedPhrases = emptyList()
        resetCorrections()
        val review = DictationReview(this, text, doubts = doubts, onCancel = {
            Diagnostics.dictation(this, "keyboard", "review cancelled")
            closeDictation()
            updateShift()
            updateSuggestions()
        }, onInsert = { edited ->
            closeDictation()
            commitDictation(edited, text, phrases)
        }, onSelection = {
            if (dictationReview != null && Engine.isReady) {
                updateShift()
                updateSuggestions()
            }
        }, onEdit = { editing ->
            val review = dictationReview ?: return@DictationReview
            val content = barRow.parent as LinearLayout
            (review.parent as? ViewGroup)?.removeView(review)
            if (editing) {
                content.visibility = View.VISIBLE
                content.addView(review, 0, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                    (64 * resources.displayMetrics.density).toInt()))
            } else {
                content.visibility = View.INVISIBLE
                inputArea.addView(review, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            }
        })
        dictationReview = review
        inflight = null
        generation++
        (barRow.parent as View).visibility = View.INVISIBLE
        inputArea.addView(review, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        mic.visibility = View.GONE
        updateShift()
        updateSuggestions()
    }

    private fun closeDictation() {
        dictationReview?.let { review ->
            dictationReview = null
            inflight = null
            generation++
            (review.parent as? ViewGroup)?.removeView(review)
            (barRow.parent as View).visibility = View.VISIBLE
            resetCorrections()
            mic.visibility = if (Settings.flag(this, Settings.DICTATION) && !isPrivate) View.VISIBLE else View.GONE
        }
        recorder?.cancel()
        recorder = null
        val panel = dictation ?: return
        dictation = null
        keysArea.removeView(panel)
        keyboard.visibility = View.VISIBLE
    }

    /** Observe while visible; saving copies remains an explicit history preference. */
    private fun watchClipboard() {
        if (!clipboardActive) return
        val manager = getSystemService(ClipboardManager::class.java) ?: return
        if (clipListener == null) {
            clipListener = ClipboardManager.OnPrimaryClipChangedListener { recordClip() }.also(manager::addPrimaryClipChangedListener)
        }
        recordClip()
    }

    private fun stopWatchingClipboard() {
        clipboardActive = false
        val manager = getSystemService(ClipboardManager::class.java)
        clipListener?.let { manager?.removePrimaryClipChangedListener(it) }
        clipListener = null
    }

    override fun onDestroy() {
        spellChecker.close()
        stopWatchingClipboard()
        super.onDestroy()
    }

    private fun currentClips(): List<ClipboardContent> = runCatching {
        ClipboardContent.read(this, getSystemService(ClipboardManager::class.java)?.primaryClip)
    }.getOrDefault(emptyList())

    private fun recordClip() {
        if (!clipboardActive) return
        val current = currentClips()
        if (current != latestClips) { inlinePasteDismissed = false; inlineBaseWords = -1 }
        latestClips = current
        refreshPasteOffer(before())
        if (Settings.flag(this, Settings.CLIPBOARD)) {
            current.filterIsInstance<ClipboardContent.Text>().asReversed().forEach {
                clipboardOp("clipboardAdd", "text" to it.value)
            }
        }
        clipboard?.show(clipboardOp("clipboardPrune"), current)
    }

    private fun refreshPasteOffer(before: String) {
        if (!::bar.isInitialized) return
        val item = latestClips.firstOrNull { it is ClipboardContent.Text ||
            (it is ClipboardContent.Image && dictationReview == null &&
                currentInputEditorInfo?.contentMimeTypes?.any { type -> android.content.ClipDescription.compareMimeTypes(it.mimeType, type) } == true)
        }
        val label = when (item) {
            is ClipboardContent.Image -> t("Paste image")
            is ClipboardContent.Text -> t("Paste")
            null -> null
        }
        val kind = when (item) {
            is ClipboardContent.Image -> SuggestionBar.PasteKind.IMAGE
            is ClipboardContent.Text -> if (android.util.Patterns.WEB_URL.matcher(item.value.trim()).matches())
                SuggestionBar.PasteKind.LINK else SuggestionBar.PasteKind.TEXT
            null -> SuggestionBar.PasteKind.TEXT
        }
        val wordCount = before.split(Regex("\\s+")).count { it.isNotEmpty() }
        if (inlineBaseWords < 0) inlineBaseWords = wordCount
        if (wordCount >= inlineBaseWords + 2) inlinePasteDismissed = true
        bar.setPasteOffer(if (isPrivate || emoji != null || emojiQuery != null) null else label, before, kind,
            preview = (item as? ClipboardContent.Text)?.value, inline = !inlinePasteDismissed) {
            // Fetch on tap so a changed/cleared clipboard can never paste a stale offer.
            if (item != null && item in currentClips()) pasteClipboard(item)
            else recordClip()
        }
    }

    private fun pasteClipboard(item: ClipboardContent) {
        inlinePasteDismissed = true
        when (item) {
            is ClipboardContent.Text -> { startTyping(before()); insert(item.value); updateSuggestions() }
            is ClipboardContent.Image -> {
                val accepted = dictationReview == null && ClipboardContent.pasteImage(item, currentInputConnection, currentInputEditorInfo)
                if (!accepted) Toast.makeText(this, t("This app cannot paste this image."), Toast.LENGTH_SHORT).show()
            }
        }
    }

    private fun clipboardOp(op: String, vararg fields: Pair<String, Any?>): List<Pair<String, Boolean>> {
        if (!Engine.isReady) return emptyList()
        val prefs = Settings.prefs(this)
        val reply = Engine.call(op, "items" to prefs.getString(Settings.CLIPBOARD_ITEMS, "[]"), *fields)
        prefs.edit().putString(Settings.CLIPBOARD_ITEMS, reply.optString("items", "[]")).apply()
        val list = reply.optJSONArray("list") ?: return emptyList()
        return List(list.length()) { list.getJSONObject(it).let { item -> item.getString("text") to item.getBoolean("pinned") } }
    }

    private fun showClipboard() {
        showQuick(false)
        closeEmoji()
        if (clipboard != null) return
        recordClip()
        val panel = ClipboardPanel(this, clipboardOp("clipboardPrune"),
            onPaste = { text -> startTyping(before()); insert(text); updateSuggestions() },
            onPin = { index, pinned -> clipboard?.show(clipboardOp("clipboardPin", "index" to index, "pinned" to pinned), currentClips()) },
            onDelete = { index -> clipboard?.show(clipboardOp("clipboardDelete", "index" to index), currentClips()) },
            onClose = ::closeClipboard,
            current = currentClips(),
            onCurrentPaste = ::pasteClipboard)
        clipboard = panel
        keysArea.addView(panel, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, keyboard.height))
        keyboard.visibility = View.INVISIBLE
    }

    private fun closeClipboard() {
        val panel = clipboard ?: return
        clipboard = null
        keysArea.removeView(panel)
        keyboard.visibility = View.VISIBLE
    }

    private var colours: ColourPanel? = null

    /** The colour editor in place of the keys; Done rebuilds the keyboard in what was chosen. */
    private fun showColours() {
        showQuick(false)
        closeEmoji()
        closeClipboard()
        if (colours != null) return
        val panel = ColourPanel(this, onDone = {
            keysArea.removeView(colours)
            colours = null
            keyboard.visibility = View.VISIBLE
            // The views were built with the old colours; build them again (after this tap returns).
            Engine.main.post { if (Settings.looks(this) != builtColors) setInputView(onCreateInputView()) }
        })
        colours = panel
        keysArea.addView(panel, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, keyboard.height))
        keyboard.visibility = View.INVISIBLE
    }

    companion object {
        /** How long after a swipe a tap still belongs to it, and how close (in key pitches) to where the finger lifted. */
        private const val SWIPE_TAP_REACH = 3f
        /** The French layouts' accent keys, merged into the next letter. */
        val DEAD_KEYS = setOf("´", "¨", "^", "`")
        /** Punctuation that ends a word and so, like space, applies auto-correction. */
        val TRIGGERS = setOf(".", ",", "?", "!", ";", ":", "។", "៕")
    }
}
