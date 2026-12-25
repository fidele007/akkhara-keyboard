//
//  KeyboardViewController.swift
//  AkkharaKeyboardExtension
//
//  The custom keyboard extension. Manages the current language / page state and
//  translates key events into edits on the text document. Ported from the
//  Android InputMethodService (R2KhmerService).
//

import UIKit
import os

class KeyboardViewController: UIInputViewController {

    private var language = KeyboardLanguage(rawValue: SharedStore.keyboardLanguageRaw) ?? .khmer
    private var page: KeyboardPage = .normal {
        didSet {
            if page != .shift { isCapsLocked = false }
            if page != .symbol, page != .symbolShift { typedOnSymbolPage = false }
        }
    }
    /// A character was typed since the English symbol page came up, so the
    /// next space returns to the letters, like the system keyboard.
    private var typedOnSymbolPage = false
    /// The page the field's keyboard type asked for, nil for a text field.
    private var fieldPage: KeyboardPage?
    /// Shift held on by a double tap; typing no longer reverts it.
    private var isCapsLocked = false
    /// The page when the last key was tapped, so a retracted touch-down
    /// letter can give back the one-shot shift it used up.
    private var pageBeforeTap: KeyboardPage = .normal
    /// The mark the diacritic key currently offers (TypingRules.diacriticMark).
    private var diacriticMark = "៉"
    /// When shift was last tapped, to spot the double tap that locks it.
    private var lastShiftTap: CFTimeInterval = 0

    private var keyboardView: KeyboardView!
    private var suggestionBar: SuggestionBarView!
    private var heightConstraint: NSLayoutConstraint!
    private var barHeightConstraint: NSLayoutConstraint!
    private var barTopConstraint: NSLayoutConstraint!

    /// The emoji panel, while open, and its bottom edge: the keyboard's while
    /// browsing, the keys' top while searching.
    private var emojiView: EmojiView?
    private var emojiBottom: NSLayoutConstraint?
    /// A search opens on the English keys (the fuller names) and may switch
    /// to Khmer; the keyboard's language is restored after.
    private var languageBeforeEmojiSearch: KeyboardLanguage?
    private var isSearchingEmoji: Bool { emojiView?.isSearching == true }
    /// The clipboard panel, while open, over the keys below the bar.
    private var clipboardView: ClipboardView?
    private var colorEditorView: ColorEditorView?
    private var dictationPanel: DictationPanelView?
    /// A dictated word being fixed with the keys: the text they type into, shown above the bar.
    private var dictationEdit: (proxy: DictationTextProxy, view: DictationEditView)?

    /// The dictated text while a word of it is being fixed, the app's field otherwise.
    override var textDocumentProxy: UITextDocumentProxy { dictationEdit?.proxy ?? super.textDocumentProxy }
    private var dictationObserver: DarwinObserver?
    private var dictationVisible = false
    private var dictationWatch: Timer?
    private var levelWatch: Timer?
    /// The app takes a moment to answer a command: until then its old state isn't news.
    private var dictationGraceUntil = Date.distantPast
    /// When a key was last tapped: a mic tap just after one is a finger overshooting the top row.
    private var lastKeyTapAt = Date.distantPast
    /// Finish was tapped: keep processing visible until the result arrives or the watchdog expires.
    private var dictationFinishing = false
    /// Checks for a copy while the keyboard is on screen (iOS sends no notice).
    private var copyWatch: Timer?

    /// Candidate sources; only ever touched on `suggestionQueue` so the
    /// UITextChecker and lexicon inside need no locking.
    private let engine = TypingEngine()
    private var suggestionProvider: SuggestionProvider { engine.suggestionProvider }

    /// Serial worker for candidate computation (BK-tree search, SQLite,
    /// segmentation). Key handling never blocks on it: `handle(action:)`
    /// returns as soon as the text edit is made and the bar refreshes when
    /// the lookup finishes. `.utility` QoS, not `.userInitiated`: the
    /// extension's CPU budget is small, and at a higher QoS a burst of
    /// keystrokes lets candidate crunching starve the main thread's touch
    /// handling — the bar may lag slightly, key presses must not.
    /// Writes the typing log (TypingLog) off the main thread.
    private let logQueue = DispatchQueue(label: "com.forcefidele.akkhara-keyboard.typing-log", qos: .utility)
    private let suggestionQueue = DispatchQueue(label: "com.forcefidele.akkhara-keyboard.suggestions",
                                                qos: .utility)
    /// Looks up the key-target odds (`prefetchLetterCounts`): one small
    /// query that must land before the next tap, so not behind the bar.
    private let letterCountQueue = DispatchQueue(label: "com.forcefidele.akkhara-keyboard.letter-counts",
                                                 qos: .userInitiated)
    /// Identifies the latest suggestion request. Guarded by `generationLock`:
    /// bumped on the main thread, read on the queue so superseded requests
    /// skip their work and never overwrite a newer bar state.
    private var suggestionGeneration = 0
    /// A condition, not a plain lock: a space waiting for its correction
    /// (settledAutocorrection) is woken the moment one is published.
    private let generationLock = NSCondition()
    /// The auto-correction the latest finished lookup found (nil: none) and
    /// the text before the cursor it was for, set on the suggestion queue
    /// the moment the lookup ends. A space typed before the bar catches up
    /// waits for it (settledAutocorrection). Guarded by `generationLock`.
    private var settled: (before: String, correction: Autocorrection?)?
    /// Each letter key tapped, lowercase, with where the tap landed in the
    /// keyboard view, latest last; backspace takes the last one back. Read
    /// against the word before the cursor, which it must spell (`taps(for:)`).
    private var letterTaps: [(letter: Unicode.Scalar, point: CGPoint)] = []
    /// The last `nextLetterCounts()` answer and the text before the cursor
    /// it was for.
    private var lastLetterCounts: (before: String, counts: [Unicode.Scalar: Int])?

    /// True while the bar shows next-word predictions (nothing being composed):
    /// picking one must append, not replace the previous word.
    private var suggestionsAreNextWords = false
    /// Khmer words picked from the bar since the last word boundary, so
    /// learning the finished run doesn't count them twice.
    private var pickedInRun: [String] = []

    /// While the user types the Khmer for a roman word the bar had none for,
    /// the Khmer typed so far (`handleTeaching`). The roman word stays in the
    /// document until it is accepted.
    private var teaching: (roman: String, khmer: String)?
    /// The language to return to: teaching switches to Khmer without saving it.
    private var languageBeforeTeaching: KeyboardLanguage?

    /// The correction a space or punctuation press would apply to `word`
    /// (iOS-style auto-correction), shown highlighted in the bar with the
    /// typed word in quotes beside it. `word` is the typed text it replaces
    /// (for Khmer, a span that may cover several segments) and `before` the
    /// document context it was computed for. Main thread only.
    private var pendingAutocorrection: Autocorrection?
    private typealias Autocorrection = (word: String, correction: String, before: String)
    /// The last auto-correction, kept while backspace is the only key pressed
    /// since: once the trailing space is gone, the bar leads with `word` so
    /// the correction can be undone.
    private var revertOffer: (word: String, correction: String)?
    /// Every correction applied lately (correction → word as typed), so
    /// putting the cursor back on one offers the typed word again, not only
    /// right after backspace. Main thread only.
    /// Oldest first, at most `appliedLimit` (a few KB): the oldest drops, never all at once.
    private var appliedHistory: [(correction: String, word: String)] = []
    private static let appliedLimit = 64
    private func rememberApplied(word: String, correction: String) {
        appliedHistory.removeAll { $0.correction == correction }
        appliedHistory.append((correction, word))
        if appliedHistory.count > Self.appliedLimit { appliedHistory.removeFirst() }
    }
    /// The offer to undo a correction to `typed`: the latest one, or an older
    /// one still in the text.
    private func revertCandidate(for typed: String) -> (word: String, correction: String)? {
        if let revert = revertOffer, revert.correction == typed { return revert }
        return appliedHistory.last { $0.correction == typed }.map { (word: $0.word, correction: typed) }
    }
    /// The text before the cursor right after the user put a word back over
    /// its auto-correction. Going on from there (space, punctuation) keeps
    /// the word; editing it first leaves only that correction barred.
    private var reverted: (before: String, word: String)?
    /// The last as-you-type Khmer fix (scheduleSettledAutocorrection), as the
    /// text it replaced and the text it left: the bar offers the text as
    /// typed while the fix is still in the run being typed.
    private var settledRevert: (word: String, correction: String)?
    /// The accent a French layout's accent key just typed, waiting to merge
    /// into the next letter (´ e → é).
    private var pendingDeadKey: Character?
    /// The last auto-correction as the text it left before the cursor (up
    /// to the correction) and the word it replaced: th, made the, may yet
    /// join the next word (th is → this). Main thread only.
    private var lastApplied: (text: String, word: String)?

    /// Whether the text ends in the space a picked or swiped English word
    /// brought with it. Punctuation typed straight after takes its place
    /// ("word ." → "word."), like the system keyboard, while Auto-Correction
    /// is on; a space the user typed is never removed.
    private var endsInPickSpace = false

    /// The word the last swipe committed, until the next key press: a
    /// runner-up picked from the bar replaces it rather than following it.
    private var swipedWord: String?
    /// The last multi-finger swipe that was logged (SwipeLog), to pair a picked runner-up with it.
    private var loggedSwipe: (id: String, words: [String])?

    /// The last swipe, kept just long enough for a tap at the spot where the
    /// finger lifted to pin the word's last letters ("guess" over "hues").
    /// Created the moment the finger lifts, because a tap can land before the
    /// decode finishes; `decode` (letters in, ranked words out) arrives later
    /// from the suggestion queue, which runs a tap's re-decode after it.
    private final class SwipeRetry {
        let end: CGPoint
        var at: Date
        var suffix = ""
        /// Every stroke and tap of the word so far (touch times), and the letters typed before it,
        /// so a stroke or tap landing soon after can be decoded together with them.
        var strokes: [SwipeStroke] = []
        var prefix = ""
        /// When the finger lifted, in touch-timestamp time.
        var liftedAt: TimeInterval = 0
        private let lock = NSLock()
        private var decoder: ((String) -> [String])?
        init(end: CGPoint, at: Date) { self.end = end; self.at = at }
        var decode: ((String) -> [String])? {
            get { lock.lock(); defer { lock.unlock() }; return decoder }
            set { lock.lock(); decoder = newValue; lock.unlock() }
        }
    }
    private var swipeRetry: SwipeRetry?
    /// How long after a swipe a tap or a new swipe still belongs to it: adapts to
    /// how long this user pauses before continuing a word (SwipePath.mergeWindow).
    /// UI tests tap slowly, so `key_swipe_tap_window` in the App Group can widen it.
    private static var swipeTapWindow: TimeInterval {
        if let fixed = fixedTapWindow { return fixed }
        return SwipePath.mergeWindow(typicalGap: typicalMergeGap, learned: Double(NinAutospace.shared.factor()))
    }
    private static var fixedTapWindow: Double? { SharedStore.defaults?.object(forKey: "key_swipe_tap_window") as? Double }
    private static var typicalMergeGap: Double { UserDefaults.standard.object(forKey: mergeGapKey) as? Double ?? SwipePath.startingGap }
    /// Whether a press `pause` s after the last lift, at `point` (the lift was at `lift`), continues
    /// that word: a press near the lift spot gets a little longer (SwipePath.continuesWord).
    private static func continuesWord(pause: TimeInterval, at point: CGPoint, lift: CGPoint, centres: [CGPoint]) -> Bool {
        if let fixed = fixedTapWindow { return pause < fixed }
        let distance = hypot(point.x - lift.x, point.y - lift.y) / SwipePath.keyUnit(of: centres)
        return SwipePath.continuesWord(pause: pause, distance: Double(distance), typicalGap: typicalMergeGap,
                                       learned: Double(NinAutospace.shared.factor()))
    }
    private static let mergeGapKey = "swipeMergeGap"
    /// The user continued a word after pausing `gap` seconds.
    private static func noteMergeGap(_ gap: TimeInterval) {
        let typical = UserDefaults.standard.object(forKey: mergeGapKey) as? Double ?? SwipePath.startingGap
        UserDefaults.standard.set(SwipePath.typicalGap(typical, after: gap), forKey: mergeGapKey)
    }
    /// Nintype merges a touch landing soon after a release whatever its distance (nearness only shortens the time needed); 3 pitches reach the other thumb's side of a word.
    private static let swipeTapReach: CGFloat = 3

    /// See `KeyButtonDelegate.swipeMergeOpen`.
    var swipeMergeOpen: Bool {
        guard let retry = swipeRetry, !retry.strokes.isEmpty, swipedWord != nil else { return false }
        // The longest a press could still join: at the lift spot itself.
        let nearest = Self.fixedTapWindow == nil ? SwipePath.mergeReduction(distance: 0, typicalGap: Self.typicalMergeGap) : 0
        return Date().timeIntervalSince(retry.at) < Self.swipeTapWindow + nearest
    }

    /// The text around the cursor when a space-bar cursor drag began, and the
    /// cursor's index into it. Read once: the proxy's context lags behind
    /// `adjustTextPosition`, so re-reading it mid-drag would miscount steps.
    private var cursorText: [Character] = []
    private var cursorIndex = 0
    /// What a backspace drag deleted, a word per step, nearest the cursor
    /// first; nil when no drag is deleting. Dragging back types them again.
    private var dragDeleted: [String]?
    private var dragDeletesWords = false

    /// Last seen return-key type; the grid reloads when the host field changes it.
    private var lastReturnKeyType: UIReturnKeyType = .default

    /// Only an explicit `.dark` request is binding; everything else follows the
    /// system appearance.
    ///
    /// `.light` is deliberately NOT treated as "force light". Safari's address
    /// bar reports `keyboardAppearance == .light` even with the system in dark
    /// mode, and the system keyboard renders dark there anyway — so honouring
    /// `.light` is what left this keyboard stuck bright-white on a dark screen.
    ///
    /// Read the style off the view CONTROLLER, not `view`/`inputView`: those two
    /// keep reporting the old style after a live light/dark switch, while the
    /// controller's (and the window's) update.
    private var baseTheme: KeyboardTheme {
        (textDocumentProxy.keyboardAppearance ?? .default) == .dark || traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }

    private var theme: KeyboardTheme {
        let base = baseTheme
        let style = SharedStore.keyStyle
        guard SharedStore.themeKeyColor != nil || SharedStore.plateColor != nil || SharedStore.plateColor2 != nil
                || SharedStore.backgroundImageColor != nil || style != .solid else { return base }
        return base.custom(keys: SharedStore.themeKeyColor, plate: SharedStore.plateColor, plate2: SharedStore.plateColor2,
                           photo: SharedStore.backgroundImageColor, style: style)
    }

    /// Themed views are built once and cached, so a light/dark switch while the
    /// keyboard is on screen needs an explicit rebuild.
    private var lastAppliedThemeIsDark: Bool?
    private var lastAppliedColors: [Int?] = []
    /// What decides how the colours and the photo look; a change rebuilds the keyboard.
    private var colorState: [Int?] {
        [SharedStore.themeKeyColor, SharedStore.plateColor, SharedStore.plateColor2, SharedStore.backgroundImageColor,
         SharedStore.backgroundImageStamp, SharedStore.keyStyle.rawValue]
    }
    private var photoView: UIView?

    override func loadView() {
        inputView = ClickingInputView(frame: .zero, inputViewStyle: .keyboard)
    }

    /// The extension is killed (the keyboard falls back to the system's) when it
    /// outgrows its memory limit; the swipe tries are the biggest thing to give back.
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        SwipeEngine.shared.dropTries()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        KeyboardFont.current = KeyboardFont(rawValue: SharedStore.keyboardFontRaw) ?? .system
        KeyboardLayouts.khmerLayout = SharedStore.selectedLayout
        KeyboardLayouts.latinLayout = SharedStore.latinLayout
        buildKeyboard()
        #if DEBUG
        AkkharaCorrector.shared.runDictationEval()
        #endif
        // Covers hosts that keep the input view alive while the user changes
        // the font in the container app, without touching Latin key labels.
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                // Delivered on the main run loop; deinit unregisters first.
                _ = Unmanaged<KeyboardViewController>.fromOpaque(observer).takeUnretainedValue().refreshSelectedFont()
            },
            SharedStore.keyboardFontChanged, nil, .deliverImmediately)
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.rebuildIfAppearanceChanged()
            }
            // Docking or floating the iPad keyboard swaps the full and phone layouts.
            registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (self: Self, _) in
                if self.isTablet != KeyboardLayouts.isTablet { self.reloadGrid() }
            }
        }
        requestSupplementaryLexicon { [weak self] lexicon in
            guard let self else { return }
            self.suggestionQueue.async { self.suggestionProvider.lexicon = lexicon }
        }
        // The corrector's BK-trees build in the background after each extension
        // launch; refresh the bar once fuzzy correction becomes available.
        AkkharaCorrector.shared.notifyWhenReady { [weak self] in
            self?.updateSuggestions()
        }
        if SharedStore.swipeEnabled {
            SwipeEngine.shared.buildIfNeeded()
        }
        // Load the neural model now, not on the first word it judges: a space
        // waits for that lookup. Off the suggestion queue, so Khmer and other
        // lookups don't queue behind it.
        if SharedStore.realWordModel == .neural, SharedStore.latinLanguages.contains(.english) {
            DispatchQueue.global(qos: .utility).async { _ = NeuralLM.bundled }
        }
        DispatchQueue.global(qos: .utility).async { _ = NeuralLM.khmer }
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                                Unmanaged.passUnretained(self).toOpaque())
        // UIKit keeps a dismissed controller's input view alive in this process, one more
        // each presentation, until the memory limit kills the keyboard. Empty it.
        viewIfLoaded?.subviews.forEach { $0.removeFromSuperview() }
    }

    private static let timingQueue = DispatchQueue(label: "timing-log", qos: .utility)

    /// Appends `line` to the timing log, keeping its last ~100 KB.
    private static func appendTimingLine(_ line: String) {
        let stamp = Date().timeIntervalSince1970
        timingQueue.async {
            guard let url = SharedStore.timingLogURL else { return }
            var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if text.utf8.count > 100_000 { text = String(text.suffix(50_000)) }
            text += String(format: "%.3f ", stamp) + line + "\n"
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // needsInputModeSwitchKey is only known once the view is about to show.
        if needsInputModeSwitchKey != KeyboardLayouts.showsGlobe || isTablet != KeyboardLayouts.isTablet { reloadGrid() }
        appliedHistory.removeAll()
        dictationVisible = true
        dictationObserver = DarwinObserver(DictationLink.stateNotification) { [weak self] in self?.dictationChanged() }
        // Our own mic replaces the system dictation button.
        hasDictationKey = SharedStore.dictationEnabled
        // The extension process survives across presentations; pick up custom
        // dictionary edits and Latin language changes made in the container
        // app since the trees and swipe lexicons were built.
        AkkharaCorrector.shared.refreshIfNeeded()
        if SharedStore.swipeEnabled {
            SwipeEngine.shared.buildIfNeeded()
        }
        AkkharaCorrector.shared.syncPersonalWithApp()
        if SharedStore.timingLogEnabled {
            TimingLog.sink = { Self.appendTimingLine($0) }
        } else {
            TimingLog.sink = nil
        }
        if SharedStore.keyboardAppGroup != SharedStore.appGroupID { SharedStore.keyboardAppGroup = SharedStore.appGroupID }
        AkkharaCorrector.shared.forgetKeptForNow()

        // Same for the font. The extension runs in a separate process, so the
        // App Group value must be refreshed before deciding whether to rebuild.
        // The switch is read before the layout so a rebuild for either uses it.
        let dotsChanged = refreshHoldDots()
        let layoutChanged = refreshSelectedLayout() || dotsChanged
        if !refreshSelectedFont() && !layoutChanged {
            // Light/dark may have changed while the keyboard was off screen.
            rebuildIfAppearanceChanged()
        }
        followKeyboardType()
        updateShift()
        // An empty field gets sentence openers before the first keystroke.
        updateSuggestions()
        dictationChanged()
        suggestionBar.updateActionButton()
        if dictationPanel != nil { startDictationWatch() }
        offerClipboardIfNew()
        watchForCopies()
    }

    /// The doubt with the bar's own suggestions for the word, in the context of the words before it,
    /// after the dictionary's nearest words (at most 8 in all).
    private func moreSuggestions(for doubt: AkkharaCorrector.DoubtfulWord, in text: String) -> AkkharaCorrector.DoubtfulWord {
        let ns = text as NSString
        let heard = ns.substring(with: doubt.range)
        let before = ns.substring(to: doubt.range.location) + heard
        let (word, prevOne, prevTwo) = engine.composingContext(before: before)
        let head = String(before.dropLast(word.count))
        let more = suggestionProvider.completions(for: word, language: .khmer, prevOne: prevOne, prevTwo: prevTwo,
                                                  isStartSentence: TypingEngine.isSentenceStart(head), sentence: TypingEngine.currentSentence(in: head))
        var alternatives = doubt.alternatives
        for candidate in more where candidate != heard && !alternatives.contains(candidate) && alternatives.count < 8 {
            alternatives.append(candidate)
        }
        return AkkharaCorrector.DoubtfulWord(range: doubt.range, alternatives: alternatives, gain: doubt.gain, source: doubt.source)
    }

    /// The id of the dictation in review, to tell the app how its phrases went in.
    private var reviewedDictation: String?
    private struct PendingDictationReview {
        let id: String
        let text: String
        let unsure: [DictationLink.Unsure]
        let phraseEnds: [Int]
        let evidence: [DictationReviewEvidence]
    }
    private var pendingDictationReview: PendingDictationReview?
    /// With typo correction off, the finished phrases already in the field while dictation goes on,
    /// and whether to stop adding them (the cursor moved): the end then inserts the rest.
    private var liveInserted = ""
    private var liveStopped = false

    /// What the panel shows: the words still to go in, not those already in the field.
    private func notYetInserted(_ text: String) -> String {
        guard !liveInserted.isEmpty, text.hasPrefix(liveInserted) else { return text }
        let rest = String(text.dropFirst(liveInserted.count)).trimmingCharacters(in: .whitespaces)
        return rest == "។" ? "" : rest  // the closing stop is never inserted
    }

    private func insertFinishedPhrases() {
        guard !dictationFinishing, !liveStopped, DictationLink.state == .listening,
              !SharedStore.dictationReviews else { return }
        let committed = DictationLink.committed
        guard committed.hasPrefix(liveInserted), committed.count > liveInserted.count else { return }
        if !liveInserted.isEmpty,
           !(textDocumentProxy.documentContextBeforeInput ?? "").hasSuffix(String(liveInserted.suffix(8))) {
            liveStopped = true
            return DictationLink.log("K", "cursor moved, live insert stopped")
        }
        let next = String(committed.dropFirst(liveInserted.count))
        liveInserted = committed
        insertDictated(next)
    }


    /// The last dictation's phrases as inserted (and which had a word fixed in review), for donation
    /// once you've moved on and its edits are done.
    private var donation: (id: String, phrases: [String], fixed: Set<Int>)?

    private func holdDonation(_ id: String, text: String, ends: [Int], fixed: Set<Int>) {
        guard !ends.isEmpty else { return }
        donation = (id, DictationLink.phrases(of: text, ends: ends), fixed)
    }

    /// Tells the app which phrases of the last dictation to train on, and as what: only those you
    /// corrected, in review or afterwards in the text, as you left them. Those the model got right
    /// teach it little; those reworded or no longer around the cursor may not match their audio.
    private func sendDonation() {
        guard let (id, phrases, fixed) = donation else { return }
        donation = nil
        let proxy = textDocumentProxy
        let before = proxy.documentContextBeforeInput, after = proxy.documentContextAfterInput
        let selected = proxy.selectedText
        let context: String? = before == nil && after == nil && selected == nil
            ? nil : (before ?? "") + (selected ?? "") + (after ?? "")
        let kept = DictationLink.donationPhrases(phrases, fixed: fixed, context: context)
        DictationLink.log("K", "donating \(kept.filter { !$0.isEmpty }.count) of \(phrases.count) phrases (review fixes \(fixed.count), host context \(context.map { String($0.utf16.count) } ?? "unavailable"))")
        DictationLink.sendInserted(id, phrases: kept)
    }

    /// The app's dictation changed: show or update the listening panel, or take the finished text.
    private func dictationChanged() {
        // iOS keeps keyboards from other fields/hosts alive while hidden. They must
        // not consume the one-shot result intended for the keyboard on screen.
        // Also covers callbacks queued before the observer was unregistered.
        guard dictationVisible else { return }
        if pendingDictationReview != nil {
            finishPendingDictationReview()
            return
        }
        if let (id, text, unsure, phraseEnds, evidence) = DictationLink.takeResult() {
            sendDonation()   // the last dictation's edits are done once the next one comes
            DictationLink.log("K", "result taken: \(text.count) chars, \(unsure.count) unsure, panel \(dictationPanel != nil ? "up" : "gone"), dictionary \(AkkharaCorrector.shared.isReady ? "ready" : "loading")")
            pendingDictationReview = PendingDictationReview(id: id, text: text, unsure: unsure, phraseEnds: phraseEnds, evidence: evidence)
            dictationFinishing = true
            dictationGraceUntil = Date().addingTimeInterval(35)
            if dictationPanel == nil { showDictationPanel() }
            dictationPanel?.update(state: .processing, partial: notYetInserted(text))
            // Cold keyboards may still be building the dictionary. An empty
            // result at that point must not silently skip review.
            AkkharaCorrector.shared.notifyWhenReady { [weak self] in self?.finishPendingDictationReview() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                guard self?.pendingDictationReview?.id == id else { return }
                self?.finishPendingDictationReview(allowUnready: true)
            }
            return
        }
        if dictationPanel?.isReviewing == true { return }
        let state = DictationLink.state
        DictationLink.log("K", "state \(state.rawValue), partial \(DictationLink.partial.count) chars, alive \(DictationLink.isAlive), finishing \(dictationFinishing)")
        suggestionBar.setDictationMic(!DictationLink.isAlive ? .off : state == .listening ? .listening : .on)
        switch state {
        case .listening, .processing:
            if dictationPanel == nil { showDictationPanel() }
            insertFinishedPhrases()
            dictationPanel?.update(state: dictationFinishing ? .processing : state, partial: notYetInserted(DictationLink.partial))
        case .ready, .off:
            // Ready can still be the old state before the app consumes Finish.
            // The result above, or the watchdog's deadline, completes that request.
            if dictationFinishing { return }
            if dictationPanel != nil, Date() > dictationGraceUntil { closeDictationPanel() }
        }
    }

    private func finishPendingDictationReview(allowUnready: Bool = false) {
        guard dictationVisible, let pending = pendingDictationReview,
              allowUnready || AkkharaCorrector.shared.isReady else { return }
        pendingDictationReview = nil
        let (id, text, unsure, phraseEnds, evidence) = (pending.id, pending.text, pending.unsure, pending.phraseEnds, pending.evidence)
        guard SharedStore.dictationReviews else {
            holdDonation(id, text: text, ends: phraseEnds, fixed: [])
            let rest = text.hasPrefix(liveInserted) ? String(text.dropFirst(liveInserted.count)) : text
            if liveInserted.isEmpty || !rest.isEmpty { insertDictated(rest) }
            closeDictationPanel()
            return
        }
        let experimental = AkkharaCorrector.shared.experimentalDictationSuggestions(in: text, evidence: evidence)
        let ordinary = AkkharaCorrector.shared.doubtfulWords(in: text, unsure: unsure)
            .filter { doubt in !experimental.contains { NSIntersectionRange($0.range, doubt.range).length > 0 } }
            .map { moreSuggestions(for: $0, in: text) }
        let doubts = (ordinary + experimental).sorted { $0.range.location < $1.range.location }
        guard !doubts.isEmpty || allowUnready else {
            holdDonation(id, text: text, ends: phraseEnds, fixed: [])
            insertDictated(text)
            closeDictationPanel()
            return
        }
        // Words that may be misheard: the panel stays (or comes back) to review them before inserting.
        DictationLink.log("K", "reviewing \(doubts.count) doubtful words")
        if dictationPanel == nil { showDictationPanel() }
        dictationFinishing = false
        dictationPanel?.review(text, doubts: doubts, phraseEnds: phraseEnds)
        reviewedDictation = id
        return
    }

    private func showDictationPanel() {
        guard dictationPanel == nil else { return }
        closeEmoji()
        closeClipboard()
        let panel = DictationPanelView(theme: theme)
        panel.onCancel = { [weak self, weak panel] in
            // Reviewing, the app is already done: ✕ just drops the text.
            if panel?.isReviewing != true { DictationLink.send(.cancel) }
            self?.closeDictationPanel()
        }
        panel.onFinish = { [weak self] in self?.finishDictation() }
        panel.onLanguage = { language in
            SharedStore.dictationLanguage = language
            DictationLink.send(.language)
        }
        panel.segment = { Self.dictatedWords(in: $0) }
        panel.suggest = { [weak self] range, text in
            self?.moreSuggestions(for: AkkharaCorrector.DoubtfulWord(range: range, alternatives: []), in: text).alternatives ?? []
        }
        panel.onEdit = { [weak self] text, selection in self?.startDictationEdit(text, selection: selection) }
        panel.onInsert = { [weak self] text, phraseEnds, fixed in
            if let id = self?.reviewedDictation {
                self?.holdDonation(id, text: text, ends: phraseEnds, fixed: fixed)
            }
            self?.insertDictated(text)
            self?.closeDictationPanel()
        }
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: suggestionBar.topAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        dictationPanel = panel
        updateCoveredViews()
        panel.update(state: DictationLink.state, partial: notYetInserted(DictationLink.partial))
        startDictationWatch()
    }

    /// The red pill, or the mic tapped again.
    private func finishDictation() {
        guard !dictationFinishing else { return }
        DictationLink.log("K", "finish tapped, state \(DictationLink.state.rawValue)")
        dictationGraceUntil = Date().addingTimeInterval(30)   // the last words are still being read
        dictationFinishing = true
        dictationPanel?.update(state: .processing, partial: notYetInserted(DictationLink.partial))
        suggestionBar.setDictationMic(.on)
        DictationLink.send(.finish)
    }

    /// The words of dictated text: Khmer runs split by the segmenter, anything else at its spaces.
    private static func dictatedWords(in text: String) -> [NSRange] {
        let ns = text as NSString
        let segmenter = AkkharaCorrector.shared.segmenter
        let runs = try! NSRegularExpression(pattern: "[\\u1780-\\u17D3\\u17DD]+|[\\p{L}\\p{M}\\p{N}'’]+")
        return runs.matches(in: text, range: NSRange(location: 0, length: ns.length)).flatMap { run -> [NSRange] in
            let piece = ns.substring(with: run.range)
            guard let segmenter, let first = piece.unicodeScalars.first, (0x1780...0x17DD).contains(first.value) else { return [run.range] }
            var location = run.range.location
            return segmenter.dictionarySegments(of: piece, whole: true).map { segment in
                let range = NSRange(location: location, length: (segment.text as NSString).length)
                location += range.length
                return range
            }
        }
    }

    /// ✎ on a dictated word: the panel gives way to the keys, which type over the word.
    private func startDictationEdit(_ text: String, selection: NSRange) {
        guard dictationEdit == nil else { return }
        let proxy = DictationTextProxy(text: text, selection: selection)
        let edit = DictationEditView(theme: theme)
        edit.onDone = { [weak self] in self?.endDictationEdit() }
        edit.onTap = { [weak self, weak proxy] offset in
            proxy?.select(NSRange(location: offset, length: 0))
            self?.textDidChange(nil)
        }
        proxy.onChange = { [weak self, weak edit, weak proxy] in
            if let proxy { edit?.show(proxy) }
            self?.view.setNeedsUpdateConstraints()
        }
        edit.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(edit)
        NSLayoutConstraint.activate([
            edit.topAnchor.constraint(equalTo: view.topAnchor),
            edit.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            edit.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        edit.show(proxy)
        dictationEdit = (proxy, edit)
        DictationLink.log("K", "editing dictated text")
        layOutDictationEdit()
    }

    /// ✓: confirm the text as typed and insert it into the host.
    private func endDictationEdit() {
        guard let (proxy, _) = dictationEdit else { return }
        let text = proxy.text as String
        dropDictationEdit()
        dictationPanel?.finishEdit(text)
    }

    private func dropDictationEdit() {
        guard let (_, edit) = dictationEdit else { return }
        edit.removeFromSuperview()
        dictationEdit = nil
        layOutDictationEdit()
    }

    /// The bar moves down for the text above it, or back up; the keys then follow the field they type in.
    private func layOutDictationEdit() {
        dictationEdit?.view.heightConstraint.constant = dictationEditorHeight
        barTopConstraint.constant = dictationEditorHeight
        heightConstraint?.constant = preferredKeyboardHeight
        updateCoveredViews()
        textDidChange(nil)
    }

    private func closeDictationPanel() {
        pendingDictationReview = nil
        liveInserted = ""
        liveStopped = false
        DictationLink.log("K", "panel closed")
        dropDictationEdit()
        dictationFinishing = false
        dictationWatch?.invalidate()
        dictationWatch = nil
        levelWatch?.invalidate()
        levelWatch = nil
        dictationPanel?.removeFromSuperview()
        dictationPanel = nil
        updateCoveredViews()
    }

    /// A panel for an app that was killed, or never answers, must not stay up forever.
    /// Meanwhile the pill's bars follow the app's voice level.
    private func startDictationWatch() {
        levelWatch?.invalidate()
        levelWatch = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.dictationPanel?.setLevel(DictationLink.state == .listening ? DictationLink.level : 0)
        }
        dictationWatch?.invalidate()
        dictationWatch = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.dictationPanel?.isReviewing == false else { return }
            // Recover results even if their Darwin notification was lost.
            self.dictationChanged()
            guard let panel = self.dictationPanel, !panel.isReviewing, Date() > self.dictationGraceUntil else { return }
            if !DictationLink.isAlive || self.dictationFinishing {
                DictationLink.log("K", "watch closes the panel: alive \(DictationLink.isAlive), finishing \(self.dictationFinishing), state \(DictationLink.state.rawValue)")
                self.closeDictationPanel()
                self.suggestionBar.setDictationMic(.off)
                self.suggestionBar.showMessage(SharedStore.localized("Dictation stopped. Tap the mic to start it again."))
            }
        }
    }

    /// Results are consumed by ID in DictationLink. Separate recordings may contain the same text.
    private func insertDictated(_ text: String) {
        guard !text.isEmpty else { return DictationLink.log("K", "result is empty, nothing to insert") }
        // The host can drop text typed the moment it becomes active, and its proxy
        // echoes it anyway: the same retrying insert as a paste.
        insertPasted(text)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The window's system edge-swipe recognizers hold back touchesBegan
        // near the screen edges, so the edge of backspace or shift registered
        // late. Keys must see their touches the moment a finger lands.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    override func viewWillDisappear(_ animated: Bool) {
        // Read the host's text before UIKit tears down the input session.
        sendDonation()
        super.viewWillDisappear(animated)
        dictationVisible = false
        dictationObserver = nil
        copyWatch?.invalidate()
        copyWatch = nil
        dictationWatch?.invalidate()
        levelWatch?.invalidate()
        closeClipboard()
        leaveTeaching()
        AkkharaCorrector.shared.savePersonal()
        AkkharaCorrector.shared.backUpToAppGroup()
    }

    /// Tracks the initial offer; line starts and empty bars can offer it again.
    /// Static: the extension process outlives each presentation.
    private static var offeredClipboardChange = -1
    /// A copy is offered beside the suggestions until it is pasted or two more words are typed.
    private static var inlineChange = -1
    private static var inlineBaseWords = 0
    private static var inlineDismissed = false

    /// Offer a paste chip for a new copy or an idle suggestion bar. Needs Full Access; without
    /// it the keyboard can't see the pasteboard at all. `has…` and
    /// `changeCount` don't trigger iOS's paste prompt — reading the value does,
    /// so that waits for the user's tap.
    private func offerClipboardIfNew(allowRepeat: Bool = false) {
        guard hasFullAccess else { return hintFullAccessOnce() }
        let pasteboard = UIPasteboard.general
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let inline = !ClipboardHistory.shouldOfferPaste(before: before)
        if inline {
            let words = before.split(whereSeparator: \.isWhitespace).count
            if Self.inlineChange != pasteboard.changeCount {
                Self.inlineChange = pasteboard.changeCount
                Self.inlineBaseWords = words
                Self.inlineDismissed = false
            }
            if words >= Self.inlineBaseWords + 2 { Self.inlineDismissed = true }
            if Self.inlineDismissed {
                suggestionBar.pasteOffer = nil
                return
            }
        }
        suggestionBar.pasteInline = inline
        guard pasteboard.hasStrings || pasteboard.hasURLs,
              !pasteboard.contains(pasteboardTypes: Self.privatePasteboardTypes) else {
            suggestionBar.pasteOffer = nil
            return
        }
        guard allowRepeat || pasteboard.changeCount != Self.offeredClipboardChange else { return }
        if pasteboard.changeCount == Self.offeredClipboardChange, suggestionBar.pasteOffer != nil { return }
        let change = pasteboard.changeCount
        Self.offeredClipboardChange = change
        // Apps often attach a URL to ordinary text, so a URL type alone isn't proof:
        // read the string (iOS asks once) and call it a link only if it is nothing else.
        let isLink = pasteboard.hasURLs && (!pasteboard.hasStrings || Self.isSingleLink(pasteboard.string))
        suggestionBar.pasteOffer = isLink ? .link : .text
        // A link copied as plain text: detectPatterns (unlike detectValues,
        // which prompts) only says what the content looks like.
        guard !isLink else { return }
        pasteboard.detectPatterns(for: [\UIPasteboard.DetectedValues.probableWebURL]) { [weak self] result in
            guard case .success(let patterns) = result, !patterns.isEmpty else { return }
            DispatchQueue.main.async {
                if UIPasteboard.general.changeCount == change,
                   self?.suggestionBar.pasteOffer == .text { self?.suggestionBar.pasteOffer = .link }
            }
        }
    }

    /// The whole string is one web address, with no other words around it.
    private static func isSingleLink(_ text: String?) -> Bool {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !text.contains(where: \.isWhitespace),
              let match = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
                .firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return false }
        return match.range.length == (text as NSString).length
    }

    private func refreshClipboardOffer() {
        if emojiView == nil, !isSearchingEmoji, teaching == nil {
            offerClipboardIfNew(allowRepeat: true)
        } else {
            suggestionBar.pasteOffer = nil
        }
    }

    private static let fullAccessHintKey = "fullAccessPasteHintShown"
    private var fullAccessHintPending = false
    private var fullAccessHintShownAt: Date?

    /// Without Full Access there is no paste chip, and the keyboard can't tell
    /// whether anything was copied, so say once what the chip needs. Shown
    /// once the next suggestions land, which would otherwise replace it.
    private func hintFullAccessOnce() {
        fullAccessHintPending = !UserDefaults.standard.bool(forKey: Self.fullAccessHintKey)
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        // Relabel the return key when moving to a field with a different action.
        let returnType = textDocumentProxy.returnKeyType ?? .default
        if returnType != lastReturnKeyType {
            lastReturnKeyType = returnType
            reloadGrid()
        }
        followKeyboardType()
        updateShift()
        updateSuggestions()
    }

    /// Number fields open on the number pad, as in Nintype; the next text
    /// field gets the letters back.
    private func followKeyboardType() {
        let wanted: KeyboardPage?
        switch textDocumentProxy.keyboardType ?? .default {
        // The number pad has ASCII digits, which number fields accept.
        case .numberPad, .decimalPad, .asciiCapableNumberPad, .numbersAndPunctuation: wanted = .number
        default: wanted = nil
        }
        guard wanted != fieldPage else { return }
        fieldPage = wanted
        page = wanted ?? .normal
        reloadGrid()
    }

    override func updateViewConstraints() {
        super.updateViewConstraints()
        dictationEdit?.view.heightConstraint.constant = dictationEditorHeight
        barTopConstraint?.constant = dictationEditorHeight
        heightConstraint?.constant = preferredKeyboardHeight
    }

    /// Rebuild when the system flips light/dark. `traitCollectionDidChange` is
    /// deprecated and is no longer delivered to code built against recent SDKs,
    /// so the iOS 17+ registration API is the one that actually fires; the
    /// override is kept for the iOS 16 deployment floor.
    private func rebuildIfAppearanceChanged() {
        guard theme.isDark != lastAppliedThemeIsDark || colorState != lastAppliedColors else { return }
        buildKeyboard()
    }

    @available(iOS, deprecated: 17.0)
    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if #unavailable(iOS 17.0) {
            rebuildIfAppearanceChanged()
        }
    }

    // MARK: - Building

    /// Reloads the grid when the shared Khmer font preference changes.
    @discardableResult
    private func refreshSelectedFont() -> Bool {
        let selected = KeyboardFont(rawValue: SharedStore.keyboardFontRaw) ?? .system
        guard selected != KeyboardFont.current else { return false }
        KeyboardFont.current = selected
        buildKeyboard()
        return true
    }

    /// Picks up the hold-dot switch from the container app.
    private func refreshHoldDots() -> Bool {
        let enabled = SharedStore.holdDotsEnabled
        guard enabled != KeyButton.showsHoldDots else { return false }
        KeyButton.showsHoldDots = enabled
        buildKeyboard()
        return true
    }

    /// Picks up a Khmer layout chosen or edited, or a Latin layout chosen,
    /// in the container app.
    @discardableResult
    private func refreshSelectedLayout() -> Bool {
        let selected = SharedStore.selectedLayout
        let latin = SharedStore.latinLayout
        guard selected != KeyboardLayouts.khmerLayout || latin != KeyboardLayouts.latinLayout else { return false }
        KeyboardLayouts.khmerLayout = selected
        KeyboardLayouts.latinLayout = latin
        SwipeEngine.shared.invalidate()
        if SharedStore.swipeEnabled {
            SwipeEngine.shared.buildIfNeeded()
        }
        buildKeyboard()
        return true
    }

    /// The docked iPad keyboard, laid out like the system's full-size one
    /// (the floating keyboard is compact and keeps the phone layout).
    private var isTablet: Bool {
        traitCollection.userInterfaceIdiom == .pad && traitCollection.horizontalSizeClass != .compact
    }

    /// Rows in the grid on screen; the keyboard height follows it.
    private var gridRowCount = 4

    /// Height of the key grid alone (excludes the suggestion bar).
    private var preferredKeysHeight: CGFloat {
        // Both languages share iOS's 54pt row, so switching language doesn't
        // resize the keyboard. Sized per row of the page on screen, so a digit
        // row adds height and a page without one is not stretched to fill it.
        let portrait = UIScreen.main.bounds.height > UIScreen.main.bounds.width
        // The iPad's keys are taller, as on its system keyboard.
        let row: CGFloat = isTablet ? (portrait ? 62 : 84) : portrait ? 54 : 44.5
        return CGFloat(gridRowCount) * row
    }

    /// The bar's height; an emoji search's field row adds to it.
    private var barHeight: CGFloat {
        SuggestionBarView.preferredHeight + (isSearchingEmoji ? EmojiView.searchRowHeight : 0)
    }

    private var dictationEditorHeight: CGFloat {
        dictationEdit?.view.preferredHeight(for: view.bounds.width) ?? 0
    }

    /// Total input-view height (suggestion bar + keys + dictated text being edited).
    private var preferredKeyboardHeight: CGFloat {
        let height = barHeight + preferredKeysHeight + dictationEditorHeight
        // In portrait the emoji panel is one height, four rows, whatever page it covers.
        let portrait = UIScreen.main.bounds.height > UIScreen.main.bounds.width
        return emojiView != nil && !isSearchingEmoji && portrait ? EmojiView.browsingHeight : height
    }

    private func buildKeyboard() {
        closeEmoji()
        closeClipboard()
        keyboardView?.removeFromSuperview()
        suggestionBar?.removeFromSuperview()
        photoView?.removeFromSuperview()
        photoView = nil
        var backdrop: UIView?
        if SharedStore.backgroundImageColor != nil, let url = SharedStore.backgroundImageURL,
           let image = UIImage(contentsOfFile: url.path) {
            let photo = UIImageView(image: image)
            photo.contentMode = .scaleAspectFill
            photo.clipsToBounds = true
            backdrop = photo
        } else if let end = SharedStore.plateColor2 {
            backdrop = GradientView(top: UIColor(rgb: SharedStore.plateColor ?? 0xDFDFE5), bottom: UIColor(rgb: end))
        }
        if let backdrop {
            backdrop.isUserInteractionEnabled = false
            backdrop.translatesAutoresizingMaskIntoConstraints = false
            self.view.insertSubview(backdrop, at: 0)
            NSLayoutConstraint.activate([
                backdrop.topAnchor.constraint(equalTo: self.view.topAnchor),
                backdrop.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),
                backdrop.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
                backdrop.trailingAnchor.constraint(equalTo: self.view.trailingAnchor)
            ])
            photoView = backdrop
        }

        let theme = self.theme
        lastAppliedThemeIsDark = theme.isDark
        lastAppliedColors = colorState
        let bar = SuggestionBarView(theme: theme)
        bar.delegate = self
        bar.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(bar)
        self.suggestionBar = bar

        let view = KeyboardView(theme: theme)
        view.delegate = self
        view.nextLetterCounts = { [weak self] in self?.nextLetterCounts() }
        // The system's handler: tap for the next keyboard, hold for the list.
        view.configureGlobe = { [weak self] control in
            control.addTarget(self, action: #selector(UIInputViewController.handleInputModeList(from:with:)), for: .allTouchEvents)
        }
        view.touchModel = AkkharaCorrector.shared.touchModel
        view.translatesAutoresizingMaskIntoConstraints = false
        let grid = currentGrid()   // also refreshes lastReturnKeyType
        gridRowCount = grid.count
        view.setGrid(grid, cacheKey: gridCacheKey())
        self.view.addSubview(view)
        self.keyboardView = view

        barHeightConstraint = bar.heightAnchor.constraint(equalToConstant: barHeight)
        barTopConstraint = bar.topAnchor.constraint(equalTo: self.view.topAnchor, constant: dictationEditorHeight)
        NSLayoutConstraint.activate([
            barHeightConstraint,
            bar.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            barTopConstraint,

            view.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            view.topAnchor.constraint(equalTo: bar.bottomAnchor),
            view.bottomAnchor.constraint(equalTo: self.view.bottomAnchor)
        ])

        if heightConstraint == nil {
            heightConstraint = self.view.heightAnchor.constraint(equalToConstant: preferredKeyboardHeight)
            heightConstraint.priority = .required - 1
            heightConstraint.isActive = true
        }
        heightConstraint.constant = preferredKeyboardHeight
        updateSuggestions()
    }

    /// Rebuild only the grid (keeps the same view; height follows the row count).
    private func reloadGrid() {
        let grid = currentGrid()   // also refreshes lastReturnKeyType
        gridRowCount = grid.count
        keyboardView.setGrid(grid, cacheKey: gridCacheKey())
        heightConstraint?.constant = preferredKeyboardHeight
    }

    /// Cache key for the current layout; must change whenever the grid's
    /// content would (the return-key label varies with the host field).
    private func gridCacheKey() -> String {
        "\(isTablet)-\(SharedStore.splitKeyboard)-\(needsInputModeSwitchKey)-\(language)-\(page)-\(isCapsLocked)-\(lastReturnKeyType.rawValue)-\(KeyboardFont.current.rawValue)-\(diacriticMark)"
    }

    /// The grid for the current language/page, with the return key relabelled
    /// to the host field's action (Search, Go, …) like Android's handleEnter
    /// IME-action dispatch.
    private func currentGrid() -> KeyboardGrid {
        KeyboardLayouts.isTablet = isTablet
        KeyboardLayouts.showsGlobe = needsInputModeSwitchKey
        KeyboardLayouts.isSplit = SharedStore.splitKeyboard
        KeyButton.tabletStyle = isTablet
        var grid = KeyboardLayouts.grid(language: language, page: page)
        diacriticMark = TypingRules.diacriticMark(before: textDocumentProxy.documentContextBeforeInput ?? "")
        if language == .khmer, page == .normal, diacriticMark != "៉" {
            grid = grid.map { $0.map { TypingRules.adaptingDiacritic($0, to: diacriticMark) } }
        }
        if isCapsLocked {
            for (r, row) in grid.enumerated() {
                for (k, key) in row.enumerated() where key.action == .unshift {
                    grid[r][k].icon = "capslock.fill"
                }
            }
        }
        lastReturnKeyType = textDocumentProxy.returnKeyType ?? .default
        guard let title = Self.returnKeyTitle(for: lastReturnKeyType) else { return grid }
        for (r, row) in grid.enumerated() {
            for (k, key) in row.enumerated() where key.action == .enter {
                // The English layout follows iOS's lowercase key titles.
                let english = language == .english
                grid[r][k] = Key(label: english ? title.lowercased() : title, action: .enter,
                                 width: key.width, isSpecial: true, fontScale: english ? 0.9 : 0.7)
            }
        }
        return grid
    }

    /// Text shown on the return key for a given action type; nil keeps the
    /// plain return icon.
    static func returnKeyTitle(for type: UIReturnKeyType) -> String? {
        switch type {
        case .go:            return "Go"
        case .google, .search, .yahoo: return "Search"
        case .send:          return "Send"
        case .done:          return "Done"
        case .next:          return "Next"
        case .join:          return "Join"
        case .route:         return "Route"
        case .continue:      return "Continue"
        case .emergencyCall: return "Call"
        default:             return nil
        }
    }

    // MARK: - Suggestions

    /// Search boxes (Spotlight, Settings) report autocorrection off while
    /// leaving everything else at its default, and the system keyboard still
    /// corrects in them. Usernames, URLs and emails opt out with a special
    /// keyboard type or spell checking off too, so those stay uncorrected.
    /// Safari's address bar (.webSearch) also corrects, but only on space.
    private var fieldAllowsCorrection: Bool {
        let proxy = textDocumentProxy
        return proxy.autocorrectionType != .no
            || ((proxy.keyboardType ?? .default) == .default && proxy.spellCheckingType != .no)
            || proxy.keyboardType == .webSearch
    }

    /// How often each character continues the word before the cursor, for
    /// `KeyboardView`'s key targets: the Latin word in the enabled
    /// languages, or the Khmer word the segmenter finds at the end of the
    /// spaceless run. Nil where keys should type as drawn: a field that opts
    /// out of correction, autocorrection off, or a Latin word not begun.
    /// Only reads what `prefetchLetterCounts()` looked up: it is asked in
    /// hit-testing, as a tap lands, where a query (waiting on the shared
    /// SQLite connection behind the suggestion lookup) delayed the key.
    private func nextLetterCounts() -> [Unicode.Scalar: Int]? {
        guard wantsLetterCounts, let last = lastLetterCounts,
              last.before == textDocumentProxy.documentContextBeforeInput ?? "" else { return nil }
        return last.counts
    }

    private var wantsLetterCounts: Bool {
        teaching == nil && !isSearchingEmoji && SharedStore.autoCorrectionEnabled && fieldAllowsCorrection
    }

    /// Looks up `nextLetterCounts()` off the main thread for the text now
    /// before the cursor, ready by the next tap. A tap that beats it types
    /// as drawn.
    private func prefetchLetterCounts() {
        guard wantsLetterCounts, let dictionary = AkkharaCorrector.shared.dictionary else { return }
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        guard lastLetterCounts?.before != before else { return }
        let language = self.language
        letterCountQueue.async { [weak self] in
            guard let self else { return }
            var counts: [Unicode.Scalar: Int] = [:]
            let word = TypingEngine.trailingWord(in: before)
            if language == .khmer {
                if word.isEmpty || TypingEngine.containsKhmer(word) {
                    counts = dictionary.nextCharacterCounts(unspaced: self.engine.composingContext(before: before).word,
                                                            lang: AkkharaDictionary.langKhmer)
                }
            } else if case let prefix = word.lowercased(), LatinText.isLatinWord(prefix) {
                counts = dictionary.nextCharacterCounts(prefix: prefix,
                                                        langs: SharedStore.latinLanguages.map(\.dbLang))
            }
            // Serial queue: answers land in the order they were asked.
            DispatchQueue.main.async { self.lastLetterCounts = (before, counts) }
        }
    }

    /// Recompute candidates and refresh the bar. While a word is being typed we
    /// show prefix completions; right after a space we show next-word predictions.
    /// The document context is captured here (the proxy is main-thread-only);
    /// the expensive lookup runs on `suggestionQueue`.
    private func updateSuggestions() {
        prefetchLetterCounts()
        let actualBefore = textDocumentProxy.documentContextBeforeInput ?? ""
        // The cursor on a word means the whole word: suggestions are for it,
        // not for the part up to the cursor. Mid-word, nothing is corrected
        // (a space there would split the word, not finish it).
        let tail = cursorWordTail()
        let before = actualBefore + tail
        let midWord = !tail.isEmpty
        // A number field gets sums and nothing else.
        if fieldPage != nil {
            scheduleSuggestions(for: actualBefore) { _, _ in
                (Calculator.suggestion(before: before).map { [$0] } ?? [], true, nil)
            }
            return
        }
        let language = self.language
        // The host can opt a field out (URLs, usernames, code), as it can for
        // the system keyboard.
        // Khmer text autocorrects whichever layout is showing, and so does a
        // roman word to Khmer while Roman → Khmer is on.
        let fieldAllows = fieldAllowsCorrection && SharedStore.autoCorrectionEnabled && !midWord
        let autocorrects = (english: fieldAllows && language == .english, khmer: fieldAllows,
                            roman: fieldAllows && SharedStore.romanCorrectionEnabled)
        let taps = autocorrects.english ? taps(for: engine.composingContext(before: before).word) : nil
        let applied = lastApplied
        scheduleSuggestions(for: actualBefore) { [weak self] isCancelled, publish in
            guard let self else { return ([], false, nil) }
            return self.engine.computeSuggestions(before: before, language: language, midWord: midWord,
                                           autocorrects: autocorrects, taps: taps, applied: applied,
                                           isCancelled: isCancelled, publish: publish)
        }
    }

    /// The rest of the word the cursor is inside, read from the proxy (main
    /// thread); empty at a word's end or start, or between words.
    private func cursorWordTail() -> String {
        let proxy = textDocumentProxy
        return TypingEngine.wordTail(before: proxy.documentContextBeforeInput ?? "",
                             after: proxy.documentContextAfterInput ?? "",
                             segmenter: AkkharaCorrector.shared.segmenter)
    }

    /// The composing word as a whole, including what follows the cursor.
    private func composingContextAtCursor() -> (word: String, prevOne: String, prevTwo: String) {
        engine.composingContext(before: (textDocumentProxy.documentContextBeforeInput ?? "") + cursorWordTail())
    }

    /// Run `compute` on the suggestion queue and apply its (candidates,
    /// areNextWords) result to the bar — unless a newer request supersedes it,
    /// in which case the work is skipped / the result dropped. `compute`
    /// receives an `isCancelled` probe to poll between its expensive stages,
    /// so a superseded lookup abandons mid-pipeline instead of running to
    /// completion, and a `publish` callback to settle its auto-correction
    /// early, before the bar's candidates are done. The bar content and `suggestionsAreNextWords` are always
    /// updated together, so a pick can never mix a fresh flag with stale
    /// candidates.
    private func scheduleSuggestions(
        for before: String? = nil,
        _ compute: @escaping (_ isCancelled: () -> Bool, _ publish: (Autocorrection?) -> Void)
            -> ([String], Bool, Autocorrection?)
    ) {
        guard suggestionBar != nil, teaching == nil else { return }
        generationLock.lock()
        suggestionGeneration += 1
        let generation = suggestionGeneration
        generationLock.unlock()
        suggestionQueue.async { [weak self] in
            guard let self, self.isCurrent(generation) else { return }
            let publish: (Autocorrection?) -> Void = { autocorrection in
                guard let before else { return }
                self.generationLock.lock()
                if generation == self.suggestionGeneration {
                    self.settled = (before, autocorrection)
                    self.generationLock.broadcast()
                }
                self.generationLock.unlock()
            }
            let (suggestions, areNextWords, autocorrection) = SearchCancellation.run({ !self.isCurrent(generation) }) {
                compute({ !self.isCurrent(generation) }, publish)
            }
            publish(autocorrection)
            DispatchQueue.main.async {
                // Not on screen: the host may be tearing the document state down
                // (UIKit races its XPC thread against the proxy reads below, which
                // crashed in -[_UITextDocumentInterface _documentState]).
                guard self.view.window != nil else { return }
                guard self.isCurrent(generation), self.teaching == nil else { return }
                // ponytail: fixed hold; suggestions the keyboard asks for as it
                // appears would otherwise wipe the Full Access hint at once.
                if let shown = self.fullAccessHintShownAt, Date().timeIntervalSince(shown) < 8 { return }
                self.suggestionsAreNextWords = areNextWords
                // The Latin word as typed leads the bar, like iOS, so it can
                // always be kept over whatever space would turn it into.
                let typed = areNextWords ? ""
                    : self.composingContextAtCursor().word
                let offersTyped = !TypingEngine.containsKhmer(typed) && typed.contains(where: \.isLetter)
                // A roman word can be taught even when Khmer is on offer: the
                // one the user wants may not be among the candidates.
                let canTeach = !areNextWords && typed.count >= 2
                    && typed.allSatisfy { ($0.isASCII && $0.isLetter) || $0 == "'" || $0 == "’" }
                    && self.language == .english && SharedStore.romanCorrectionEnabled
                    && SharedStore.wordLearningEnabled
                    && self.fieldAllowsCorrection && self.emojiView == nil
                // A mend that looks the same (ប្រឆំាង → ប្រឆាំង) still applies on
                // space, but two identical-looking words in the bar would only
                // puzzle: the bar shows the plain suggestions.
                if let autocorrection, !KhmerAutocorrect.looksSame(autocorrection.word, autocorrection.correction) {
                    // iOS's bar: the typed word in quotes, then the correction.
                    self.pendingAutocorrection = autocorrection
                    let rest = suggestions.filter { $0 != autocorrection.correction }
                    self.suggestionBar.setSuggestions(
                        self.addingEmoji(for: typed, to: [autocorrection.word, autocorrection.correction] + rest),
                        highlighting: autocorrection.correction, quoting: autocorrection.word, canTeach: canTeach)
                } else {
                    self.pendingAutocorrection = autocorrection
                    var candidates = offersTyped ? [typed] + suggestions.filter { $0 != typed } : suggestions
                    // Backspace removed the space after an auto-correction:
                    // lead with the word as first typed, to go back to it.
                    if !areNextWords, let revert = self.revertCandidate(for: typed) {
                        candidates = [revert.word] + candidates.filter { $0 != revert.word }
                    }
                    // An as-you-type fix leads with the text as typed, in quotes.
                    let restore = areNextWords ? nil : self.settledRestore()
                    if let restore {
                        candidates = [restore.typed] + candidates.filter { $0 != restore.typed }
                    }
                    self.suggestionBar.setSuggestions(self.addingEmoji(for: typed, to: candidates),
                                                      quoting: restore?.typed, canTeach: canTeach)
                }
                self.refreshClipboardOffer()
                if self.fullAccessHintPending {
                    self.fullAccessHintPending = false
                    self.fullAccessHintShownAt = Date()
                    UserDefaults.standard.set(true, forKey: Self.fullAccessHintKey)
                    self.suggestionBar.showMessage(SharedStore.localized("Turn on “Allow Full Access” in Settings › General › Keyboard › Keyboards › អក្ខរ-Akkhara to paste what you copied."), onTap: { [weak self] in self?.openAppSettings() })
                }
            }
        }
    }

    /// `candidates` with the emoji for the typed `word` ("cat" → 🐈) from the
    /// bar's third slot, the last one on screen, as iOS offers it: the best
    /// emoji shows, the others wait under the bar's chevron. Not in URL,
    /// email or password fields.
    private func addingEmoji(for word: String, to candidates: [String]) -> [String] {
        let proxy = textDocumentProxy
        guard !word.isEmpty, proxy.isSecureTextEntry != true,
              ![.URL, .emailAddress].contains(proxy.keyboardType ?? .default),
              case let emoji = EmojiCatalog.suggestions(for: word), !emoji.isEmpty else { return candidates }
        var output = candidates.filter { !emoji.contains($0) }
        output.insert(contentsOf: emoji, at: min(2, output.count))
        return output
    }

    private func isCurrent(_ generation: Int) -> Bool {
        generationLock.lock(); defer { generationLock.unlock() }
        return generation == suggestionGeneration
    }

    /// As you type, fix a Khmer typo the next word has settled
    /// (KhmerAutocorrect.correctRun, settled): Khmer seldom has the space
    /// auto-correction would wait for. The fix goes in at once, as Latin's
    /// does on space, and the bar offers the text as typed (settledRevert).
    private func scheduleSettledAutocorrection() {
        guard fieldAllowsCorrection, SharedStore.autoCorrectionEnabled, cursorWordTail().isEmpty else { return }
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        guard TypingEngine.containsKhmer(TypingEngine.trailingWord(in: before)) else { return }
        suggestionQueue.async { [weak self] in
            guard let self, let fix = self.engine.khmerAutocorrection(before: before, settled: true) else { return }
            DispatchQueue.main.async {
                // Typed on meanwhile: the next keystroke looks again.
                guard self.textDocumentProxy.documentContextBeforeInput == before else { return }
                self.replaceBeforeCursor(scalarCount: fix.word.unicodeScalars.count, with: fix.correction)
                self.settledRevert = fix
                if !KhmerAutocorrect.looksSame(fix.word, fix.correction) { self.rememberApplied(word: fix.word, correction: fix.correction) }
                self.logCorrection(.applied, typed: fix.word, correction: fix.correction, before: before, asYouType: true)
                self.updateSuggestions()
            }
        }
    }

    /// The last as-you-type fix while it's still in the run before the
    /// cursor, as the text from it to the cursor as typed and as fixed.
    private func settledRestore() -> (typed: String, corrected: String)? {
        guard let revert = settledRevert else { return nil }
        let run = Array(TypingEngine.trailingWord(in: textDocumentProxy.documentContextBeforeInput ?? "").unicodeScalars)
        let fixed = Array(revert.correction.unicodeScalars)
        guard fixed.count <= run.count,
              let start = (0...(run.count - fixed.count)).last(where: { Array(run[$0..<($0 + fixed.count)]) == fixed })
        else { return nil }
        let rest = String(String.UnicodeScalarView(run[(start + fixed.count)...]))
        return (revert.word + rest, revert.correction + rest)
    }

    // MARK: - Precise deletion

    /// Replace the last `scalarCount` scalars before the cursor with
    /// `replacement`, robust to the host's backspace granularity (see
    /// TextReplacer).
    private func replaceBeforeCursor(scalarCount: Int, with replacement: String) {
        let proxy = textDocumentProxy
        TextReplacer.replaceBeforeCursor(scalarCount: scalarCount, replacement: replacement,
                                         context: { proxy.documentContextBeforeInput },
                                         deleteBackward: { proxy.deleteBackward() },
                                         insert: { proxy.insertText($0) })
    }

    // MARK: - Learning

    /// Fields that turn autocorrection off (codes, usernames, URLs) teach
    /// nothing, and nor do ones that hold credentials, addresses or
    /// searches whatever they allow: what's typed there isn't the user's
    /// writing, and may be private.
    private var learnsFromTyping: Bool {
        let proxy = textDocumentProxy
        return SharedStore.wordLearningEnabled && fieldAllowsCorrection && proxy.isSecureTextEntry != true
            && ![.emailAddress, .URL, .webSearch, .twitter].contains(proxy.keyboardType ?? .default)
            && !Self.privateContentTypes.contains { $0 == proxy.textContentType }
    }

    private static let privateContentTypes: [UITextContentType] = [
        .username, .password, .newPassword, .oneTimeCode, .emailAddress, .URL,
        .creditCardNumber, .telephoneNumber, .postalCode, .fullStreetAddress,
        .streetAddressLine1, .streetAddressLine2, .addressCity, .addressState, .location,
    ]

    /// The two words a pick from the bar follows (older first). A
    /// prediction follows the whole run; a completion replaces its end.
    private func pickContext() -> (one: String, two: String) {
        let ctx = engine.composingContext(before: textDocumentProxy.documentContextBeforeInput ?? "")
        return suggestionsAreNextWords && !ctx.word.isEmpty
            ? (ctx.prevTwo, ctx.word) : (ctx.prevOne, ctx.prevTwo)
    }

    /// Count a Khmer word picked from the bar, in the context it goes into.
    private func learnPick(_ word: String, after context: (one: String, two: String)) {
        guard learnsFromTyping else { return }
        AkkharaCorrector.shared.learnWord(word, prevOne: context.one, prevTwo: context.two)
        pickedInRun.append(word)
    }

    /// Learn the Khmer run a space, return or punctuation mark just ended
    /// (TypingEngine.learnFinishedRun), less the words already learned as picks.
    private func learnFinishedRun() {
        let picked = pickedInRun
        pickedInRun = []
        guard learnsFromTyping,
              let letters = engine.learnFinishedRun(before: textDocumentProxy.documentContextBeforeInput ?? "",
                                                    picked: picked) else { return }
        learnTouches(spelling: letters)
    }

    /// Learn the Latin word a space, return or punctuation mark just ended
    /// (TypingEngine.learnFinishedLatinWord).
    private func learnFinishedLatinWord() {
        guard learnsFromTyping,
              let letters = engine.learnFinishedLatinWord(before: textDocumentProxy.documentContextBeforeInput ?? "",
                                                          applied: lastApplied?.text) else { return }
        learnTouches(spelling: letters)
    }

    /// Teach the touch model (TouchModel) the taps behind `letters`, just
    /// committed, when the latest letter taps spell them: typed as tapped,
    /// nothing corrected or picked. A run longer than the taps kept is
    /// judged on the part they cover.
    private func learnTouches(spelling letters: [Unicode.Scalar]) {
        let count = min(letters.count, letterTaps.count)
        guard let keyboardView, count > 0, case let recent = letterTaps.suffix(count),
              recent.map(\.letter) == Array(letters.suffix(count)) else { return }
        let centres = keyboardView.letterKeyCentres(drawn: true)
        AkkharaCorrector.shared.learnTouches(Array(recent), centres: centres,
                                             pitch: SwipeDecoder.pitch(of: Array(centres.values)))
        keyboardView.touchModel = AkkharaCorrector.shared.touchModel
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.heightConstraint?.constant = self.preferredKeyboardHeight
        })
    }
}

// MARK: - Key handling

extension KeyboardViewController: KeyButtonDelegate {

    func keyButtonDidHold(_ button: KeyButton) {
        guard button.key.action == .dismissKeyboard else { return }
        SharedStore.splitKeyboard.toggle()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        reloadGrid()
    }

    func keyButton(_ button: KeyButton, didTap key: Key) {
        lastKeyTapAt = Date()
        if applySwipeSuffix(tapped: key, on: button) { return }
        if case .character(let text) = key.action, case let scalars = text.lowercased().unicodeScalars,
           scalars.count == 1, let letter = scalars.first, CharacterSet.letters.contains(letter) {
            letterTaps.append((letter, button.convert(button.touchStart, to: keyboardView)))
            if letterTaps.count > 64 { letterTaps.removeFirst(32) }
        } else if key.action == .backspace {
            _ = letterTaps.popLast()
        }
        handle(action: key.action)
    }

    /// A tap at the spot a swipe just ended adds to that word instead of
    /// starting a new one: the decode is redone with the tapped letter as the
    /// word's last. True when the tap was consumed.
    private func applySwipeSuffix(tapped key: Key, on button: KeyButton) -> Bool {
        guard let retry = swipeRetry,
              case .character(let text) = key.action, text.unicodeScalars.count == 1,
              let keyboardView, case let centres = keyboardView.characterKeyCentres(), !centres.isEmpty,
              case let point = button.convert(button.touchStart, to: keyboardView),
              Self.continuesWord(pause: Date().timeIntervalSince(retry.at), at: point, lift: retry.end, centres: centres),
              hypot(point.x - retry.end.x, point.y - retry.end.y)
                < Self.swipeTapReach * SwipeDecoder.pitch(of: centres)
        else { return false }
        let suffix = retry.suffix + text
        retry.at = Date()
        suggestionQueue.async { [weak self] in
            let words = retry.decode?(suffix) ?? []
            DispatchQueue.main.async {
                guard let self else { return }
                // The swipe's own commit was posted first, so its word is in place.
                let before = self.textDocumentProxy.documentContextBeforeInput ?? ""
                guard let swiped = self.swipedWord, self.swipeRetry === retry, let top = words.first,
                      let span = [swiped + " ", swiped].first(where: before.hasSuffix)
                else {
                    // No word ends that way: it was an ordinary tap after all.
                    retry.at = .distantPast
                    self.keyButton(button, didTap: key)
                    return
                }
                UIDevice.current.playInputClick()
                retry.suffix = suffix
                self.suggestionsAreNextWords = false
                self.commit(suggestion: top, replacing: span, followWithPredictions: false, spaceAfter: SharedStore.swipeAutospace)
                self.swipedWord = top
                self.suggestionBar.setSuggestions(Array(words.dropFirst()), highlighting: nil)
            }
        }
        return true
    }

    /// Where each letter of `word` was tapped, when the latest letter taps
    /// spell it; nil when it was typed some other way (a pick, a swipe,
    /// moving the cursor into an old word).
    private func taps(for word: String) -> LatinRanker.Taps? {
        let scalars = Array(word.lowercased().unicodeScalars)
        guard !scalars.isEmpty, letterTaps.count >= scalars.count,
              case let recent = letterTaps.suffix(scalars.count), recent.map(\.letter) == scalars,
              let keyboardView, case let centres = keyboardView.letterKeyCentres(), !centres.isEmpty
        else { return nil }
        return LatinRanker.Taps(points: recent.map(\.point), centres: centres,
                                pitch: SwipeDecoder.pitch(of: Array(centres.values)))
    }

    var isSwipeEnabled: Bool { SharedStore.swipeEnabled && teaching == nil }
    var nintypeTouches: Bool { SharedStore.nintypeTouches && SharedStore.swipeEngine == .nintype }

    /// A character picked from a key's hold-to-reveal popup.
    func keyButton(_ button: KeyButton, didSelect text: String) {
        if let emojiView, emojiView.isSearching { emojiView.query += text; return }
        suggestionBar.pasteOffer = nil
        UIDevice.current.playInputClick()
        // A held-key alternate is Khmer for the word being taught, not text.
        if handleTeaching(.character(text)) { return }
        // A flicked ំ after ញ is ខ្ញុំ, as when tapped.
        if language == .khmer,
           let shortcut = TypingRules.khmerShortcut(text, before: textDocumentProxy.documentContextBeforeInput ?? "") {
            pendingAutocorrection = nil
            replaceBeforeCursor(scalarCount: shortcut.replacing, with: shortcut.with)
        } else {
            textDocumentProxy.insertText(text)
        }
        noteSymbolTyped()
        updateShift()
        updateSuggestions()
    }

    func keyButtonDidBeginCursorMove(_ button: KeyButton) {
        // ponytail: the drag can't leave the proxy's context window (a few
        // hundred characters); lifting and dragging again extends it.
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let selected = textDocumentProxy.selectedText ?? ""
        cursorText = Array(before + selected + (textDocumentProxy.documentContextAfterInput ?? ""))
        cursorIndex = (before + selected).count
        if !selected.isEmpty {
            // A zero offset collapses to the selection's end. Include that
            // text above so Select All still leaves a range to drag through.
            textDocumentProxy.adjustTextPosition(byCharacterOffset: 0)
        }
        // A pending correction refers to the old cursor position.
        pendingAutocorrection = nil
        suggestionBar.pasteOffer = nil
    }

    func keyButton(_ button: KeyButton, didMoveCursorBy steps: Int) {
        let move = TypingRules.cursorMove(in: cursorText, from: cursorIndex, steps: steps)
        cursorIndex = move.index
        if move.offset != 0 {
            textDocumentProxy.adjustTextPosition(byCharacterOffset: move.offset)
            endsInPickSpace = false
        }
    }

    func keyButtonDidEndCursorMove(_ button: KeyButton) {
        cursorText = []
        updateShift()
        updateSuggestions()
    }

    func keyButtonDidBeginDragDelete(_ button: KeyButton) {
        if isSearchingEmoji {
            dragDeleted = []
            dragDeletesWords = SharedStore.dragDeleteByWord
            return
        }
        guard teaching == nil else { return }
        // A host's inline completion (Spotlight) is selected text: the first
        // backspace only removes it, so clear it before counting characters.
        if !(textDocumentProxy.selectedText ?? "").isEmpty { textDocumentProxy.deleteBackward() }
        dragDeleted = []
        dragDeletesWords = SharedStore.dragDeleteByWord
        pendingAutocorrection = nil
        revertOffer = nil
        suggestionBar.pasteOffer = nil
    }

    func keyButton(_ button: KeyButton, didDragDeleteCharacters count: Int) {
        guard var deleted = dragDeleted, deleted.count != count else { return }
        if let emojiView, emojiView.isSearching {
            var query = emojiView.query
            while deleted.count < count {
                let chunk = TypingRules.dragDeleteChunk(before: query, byWord: dragDeletesWords)
                guard !chunk.isEmpty else { break }
                query = String(query.dropLast(chunk.count))
                deleted.append(chunk)
                UIDevice.current.playInputClick()
            }
            while deleted.count > count, let chunk = deleted.popLast() {
                query += chunk
                UIDevice.current.playInputClick()
            }
            dragDeleted = deleted
            if query != emojiView.query { emojiView.query = query }
            return
        }
        // Edit the proxy directly so correction, learning and shortcuts don't run.
        while deleted.count < count {
            let chunk = TypingRules.dragDeleteChunk(before: textDocumentProxy.documentContextBeforeInput ?? "", byWord: dragDeletesWords)
            guard !chunk.isEmpty else { break }
            let before = textDocumentProxy.documentContextBeforeInput
            replaceBeforeCursor(scalarCount: chunk.unicodeScalars.count, with: "")
            guard textDocumentProxy.documentContextBeforeInput != before else { break }   // host refused (or re-completed); don't count it
            deleted.append(chunk)
            UIDevice.current.playInputClick()
        }
        while deleted.count > count, let chunk = deleted.popLast() {
            textDocumentProxy.insertText(chunk)
            UIDevice.current.playInputClick()
        }
        dragDeleted = deleted
    }

    func keyButtonDidEndDragDelete(_ button: KeyButton) {
        guard dragDeleted != nil else { return }
        dragDeleted = nil
        guard !isSearchingEmoji else { return }
        updateShift()
        updateSuggestions()
    }

    /// The gesture turned out to be a swipe, so take back what the key already
    /// inserted. Goes through TextReplacer rather than a single
    /// deleteBackward(): a sub-label can be more than one scalar (ាំ, េះ), and
    /// hosts differ on how much one backspace removes.
    func keyButton(_ button: KeyButton, didRetract text: String) {
        if let emojiView, emojiView.isSearching {
            emojiView.query = String(String.UnicodeScalarView(
                emojiView.query.unicodeScalars.dropLast(text.unicodeScalars.count)))
            return
        }
        replaceBeforeCursor(scalarCount: text.unicodeScalars.count, with: "")
        // The letter typed on touch-down turned shift off; a swipe that
        // starts there should still be capitalized.
        if pageBeforeTap == .shift, page == .normal {
            page = .shift
            reloadGrid()
        }
    }

    /// Decode a finished swipe and commit its best word, with the runners-up
    /// left in the suggestion bar so one tap corrects it.
    func keyButton(_ button: KeyButton, didSwipe path: [CGPoint], times: [TimeInterval], taps: [CGPoint], strokes: [SwipeStroke], touches: [SwipeStroke]) {
        // The swipe already retracted the key it started on; when no word
        // comes out, type that key rather than silently losing it.
        let typeStartKey: () -> Void = { [weak self] in self?.handle(action: button.key.action) }
        // One finger through the space bar types a word per piece (Nintype's SpaceCompleter).
        if strokes.isEmpty, taps.isEmpty, emojiView?.isSearching != true, let keyboardView,
           let space = keyboardView.spaceKeyFrame() {
            let pitch = SwipeDecoder.pitch(of: keyboardView.characterKeyCentres())
            let split = SwipePath.splitAtSpace(path, times: times, space: space, minLength: pitch / 2)
            if split.crossed {
                if split.pieces.isEmpty { typeStartKey() }
                swipeWords(split.pieces[...], first: true, endsOnSpace: split.endsOnSpace, button: button, typeStartKey: typeStartKey)
                return
            }
        }
        decodeSwipe(button, path: path, times: times, taps: taps, strokes: strokes, touches: touches, typeStartKey: typeStartKey)
    }

    /// Each piece of a swipe cut at the space bar, in turn, a space between words.
    private func swipeWords(_ pieces: ArraySlice<SwipePath.Piece>, first: Bool, endsOnSpace: Bool,
                            button: KeyButton, typeStartKey: @escaping () -> Void) {
        let spaceIfNeeded = { [weak self] in
            guard let self, let before = self.textDocumentProxy.documentContextBeforeInput,
                  !before.isEmpty, before.last?.isWhitespace == false else { return }
            self.handle(action: .space)
        }
        guard let piece = pieces.first else {
            if endsOnSpace { spaceIfNeeded() }
            return
        }
        if !first { spaceIfNeeded() }
        decodeSwipe(button, path: piece.points, times: piece.times, taps: [], strokes: [],
                    touches: [SwipeStroke(points: piece.points, times: piece.times)],
                    typeStartKey: first ? typeStartKey : {}, joinable: first) { [weak self] in
            self?.swipeWords(pieces.dropFirst(), first: false, endsOnSpace: endsOnSpace, button: button, typeStartKey: typeStartKey)
        }
    }

    /// `joinable`: the swipe may continue the word swiped just before (timed merge).
    /// `then` runs on the main thread once the word is in.
    private func decodeSwipe(_ button: KeyButton, path: [CGPoint], times: [TimeInterval], taps: [CGPoint], strokes: [SwipeStroke], touches: [SwipeStroke],
                             typeStartKey: @escaping () -> Void, joinable: Bool = true, then: (() -> Void)? = nil) {
        // An emoji search takes the word into its query, not the document.
        let searchView = emojiView?.isSearching == true ? emojiView : nil
        // English shift is the same keys in capitals, so a swipe there (as
        // auto-capitalization leaves it at a sentence start) decodes like one
        // on the normal page and is capitalized after.
        let shifted = language == .english && page == .shift
        let capsLocked = isCapsLocked
        guard page == .normal || shifted,
              let lexicon = SwipeEngine.shared.lexicon(for: language),
              let keyboardView,
              // A lexicon built for another layout would index the wrong keys.
              keyboardView.characterKeyCentres().count == lexicon.keyCount
        else { typeStartKey(); then?(); return }

        suggestionBar.pasteOffer = nil
        UIDevice.current.playInputClick()
        let previous = swipeRetry
        let retry = SwipeRetry(end: path.last ?? .zero, at: Date())
        swipeRetry = retry
        retry.liftedAt = ProcessInfo.processInfo.systemUptime

        // Everything touching the proxy or the view hierarchy is read here, on
        // the main thread, before any of it crosses to the suggestion queue.
        let centres = keyboardView.characterKeyCentres(aim: 0.5)
        // Where the finger paused (more than ~a third of a key from where it was), for doubled letters.
        let pauses = SwipePath.dwells(path, times: times, radius: SwipeDecoder.pitch(of: centres) * 0.3)
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let context = engine.composingContext(before: before)
        // A swipe starting soon after another one's lift continues its word (Nintype's
        // timed merge): "look" lifted, "ing" swiped, is "looking", not "look ing".
        let startedAt = strokes.compactMap { $0.times.first }.min() ?? times.first ?? .infinity
        var merged: (strokes: [SwipeStroke], prefix: String, span: String)?
        if joinable, let previous, !previous.strokes.isEmpty, let swiped = swipedWord,
           let startPoint = strokes.min(by: { ($0.times.first ?? 0) < ($1.times.first ?? 0) })?.points.first ?? path.first,
           Self.continuesWord(pause: startedAt - previous.liftedAt, at: startPoint, lift: previous.end, centres: centres),
           let span = [swiped + " ", swiped].first(where: before.hasSuffix) {
            merged = (previous.strokes, previous.prefix, span)
            Self.noteMergeGap(startedAt - previous.liftedAt)
        }
        let previousWord = merged == nil ? context.prevTwo : engine.composingContext(before: String(before.dropLast(merged!.span.count))).prevTwo
        let isKhmer = language == .khmer
        let swipeLanguage = language
        let displayScale = view.traitCollection.displayScale > 0 ? view.traitCollection.displayScale : 3
        // "Nintype touches" also decodes in Nintype's own units (NintypeDecoder.pointDensity / pointUIScale).
        let ninUnits = nintypeTouches
        // Nintype's autospace time f T is this user's typical pause before continuing a word (see swipeTapWindow).
        let typicalGap = UserDefaults.standard.object(forKey: Self.mergeGapKey) as? Double ?? SwipePath.startingGap
        let dictionary = AkkharaCorrector.shared.dictionary
        // More than one finger took part: log how it looked and was decoded (SwipeLog), for tuning.
        let fingers = keyboardView.lastSwipeFingers
        let swipeLog: (url: URL, id: String, language: String, page: String, board: CGSize)? =
            SharedStore.swipeLogEnabled && fieldAllowsLogging && searchView == nil
            ? SharedStore.swipeLogURL.map { ($0, SwipeLog.newID(), language.rawValue, shifted ? "shift" : "normal", keyboardView.bounds.size) }
            : nil

        // Strokes and taps with their touch times; a word-so-far swipe keeps them so a later stroke can join.
        let tapStrokes = taps.enumerated().map {
            SwipeStroke(points: [$0.element], times: [fingers.tapTimes.indices.contains($0.offset) ? fingers.tapTimes[$0.offset] : 0])
        }
        // The Nintype-style engine reads every touch as it was; the Current one the strokes and taps cut for it.
        let engineChoice = SharedStore.swipeEngine
        if engineChoice == .current { SwipeEngine.shared.dropTries() }
        let ownStrokes = engineChoice == .nintype && !touches.isEmpty ? touches
            : strokes.isEmpty ? [SwipeStroke(points: path, times: times)] : strokes + tapStrokes
        let allStrokes = (merged?.strokes ?? []) + ownStrokes
        let useStrokes = !strokes.isEmpty || merged != nil
        let prefixWord = merged?.prefix ?? context.word
        retry.strokes = allStrokes

        suggestionQueue.async { [weak self] in
            guard let self else { return }
            // Pairs are counted in the language the sentence is written in.
            let langCode = isKhmer ? AkkharaDictionary.langKhmer
                : self.suggestionProvider.latinLanguages(prevOne: context.prevOne, prevTwo: context.prevTwo)
                    .first?.dbLang ?? AkkharaDictionary.langEnglish
            let decoder = SwipeDecoder(lexicon: lexicon, keyCentres: centres)
            let nintype = engineChoice == .nintype
                ? SwipeEngine.shared.trie(for: swipeLanguage).map { trie -> NintypeDecoder in
                    var d = ninUnits
                        ? NintypeDecoder(lexicon: lexicon, keyCentres: centres, trie: trie,
                                         density: NintypeDecoder.pointDensity, uiScale: NintypeDecoder.pointUIScale)
                        : NintypeDecoder(lexicon: lexicon, keyCentres: centres, trie: trie, density: displayScale)
                    d.params.autospaceDelay = Float(max(0.1, typicalGap))
                    d.autospace = .shared
                    return d
                }
                : nil
            let bigramCount: (String) -> Int = { candidate in
                guard !previousWord.isEmpty, previousWord != "<s>" else { return 0 }
                return dictionary?.counts(for: ["\(previousWord) \(candidate)"],
                                          lang: langCode).values.first ?? 0
            }
            // Letters tapped before the swipe start its word ("un" + swipe →
            // "unbelievable"). Spaceless Khmer can't tell a word continued from
            // a new one, so there the better-scoring decode decides; a Latin
            // swipe glued to letters always continues them.
            // Fingers one after another keep a stroke each, with the taps as soft
            // evidence; otherwise the one merged path.
            let fresh = nintype != nil ? nintype!.scored(touches: allStrokes, bigramCount: bigramCount)
                : !useStrokes
                ? decoder.scored(path: path, pauses: pauses, forced: taps, bigramCount: bigramCount)
                : decoder.scoredStrokes(allStrokes, bigramCount: bigramCount)
            let prefixed = prefixWord.isEmpty || searchView != nil ? []
                : nintype != nil ? nintype!.scored(touches: allStrokes, prefix: prefixWord, bigramCount: bigramCount)
                : !useStrokes
                    ? decoder.scored(path: path, prefix: prefixWord, pauses: pauses, forced: taps, bigramCount: bigramCount)
                    : decoder.scoredStrokes(allStrokes, prefix: prefixWord, bigramCount: bigramCount)
            let continues = prefixed.first.map { top in
                !isKhmer || fresh.first.map { top.score <= $0.score } ?? true
            } ?? false
            let finish: (String) -> String = { word in
                guard shifted else { return word }
                return capsLocked ? word.uppercased() : word.prefix(1).uppercased() + word.dropFirst()
            }
            let words = (continues ? prefixed : fresh).map(\.word).map(finish)
            retry.decode = { suffix in
                (nintype != nil
                    ? nintype!.scored(touches: allStrokes, prefix: continues ? prefixWord : "", suffix: suffix, bigramCount: bigramCount)
                    : !useStrokes
                    ? decoder.scored(path: path, prefix: continues ? prefixWord : "", suffix: suffix,
                                     pauses: pauses, forced: taps, bigramCount: bigramCount)
                    : decoder.scoredStrokes(allStrokes, prefix: continues ? prefixWord : "", suffix: suffix,
                                            bigramCount: bigramCount)).map(\.word).map(finish)
            }
            if let swipeLog {
                let event = SwipeLog.decoded(
                    id: swipeLog.id, language: swipeLog.language, page: swipeLog.page, board: swipeLog.board,
                    pitch: SwipeDecoder.pitch(of: centres), strokes: strokes, path: path, pathTimes: times,
                    taps: zip(taps, fingers.tapTimes).map { SwipeStroke(points: [$0], times: [$1]) },
                    fingers: fingers.count, turns: fingers.turns, words: words,
                    nintype: nintype.map { _ in
                        SwipeLog.NintypeInput(touches: allStrokes, keys: centres,
                                              density: ninUnits ? NintypeDecoder.pointDensity : displayScale,
                                              uiScale: ninUnits ? NintypeDecoder.pointUIScale : 1,
                                              prefix: continues ? prefixWord : "", gap: max(0.1, typicalGap),
                                              ms: (ProcessInfo.processInfo.systemUptime - retry.liftedAt) * 1000)
                    })
                self.logQueue.async { SwipeLog.append(event, to: swipeLog.url) }
            }
            DispatchQueue.main.async {
                defer { then?() }
                self.loggedSwipe = swipeLog.map { ($0.id, words) }
                guard let top = words.first else { self.swipeRetry = nil; typeStartKey(); return }
                if let searchView { searchView.query += top; return }
                retry.prefix = continues ? prefixWord : ""
                if let merged, (self.textDocumentProxy.documentContextBeforeInput ?? "").hasSuffix(merged.span) {
                    // The stroke joined the word before it: that word is replaced by the one both spell.
                    self.suggestionsAreNextWords = false
                    self.commit(suggestion: top, replacing: merged.span, followWithPredictions: false, spaceAfter: SharedStore.swipeAutospace)
                } else if continues {
                    // The decoded word holds the tapped prefix, so it replaces it.
                    self.suggestionsAreNextWords = false
                    self.commit(suggestion: top, replacing: context.word, followWithPredictions: false, spaceAfter: SharedStore.swipeAutospace)
                } else {
                    // A swipe otherwise produces a NEW word rather than
                    // replacing the one being composed, which is exactly what
                    // the next-word branch of commit(suggestion:) does —
                    // including the space after English.
                    self.suggestionsAreNextWords = true
                    self.commit(suggestion: top, followWithPredictions: false, spaceAfter: SharedStore.swipeAutospace)
                }
                self.swipedWord = top
                self.suggestionBar.setSuggestions(Array(words.dropFirst()), highlighting: nil)
                self.refreshClipboardOffer()
            }
        }
    }

    private func handle(action: KeyAction) {
        // The whole press, learning included (its defer runs before this one).
        let pressSignpost = action == .space ? typingSignposter.beginInterval("Space") : nil
        defer { if let pressSignpost { typingSignposter.endInterval("Space", pressSignpost) } }
        let proxy = textDocumentProxy
        // Typing dismisses the clipboard chip, like the system keyboard.
        // Return keeps it: it adds no word, so the bar has nothing to replace it.
        if action != .enter, !suggestionBar.pasteInline { suggestionBar.pasteOffer = nil }
        // System key click (respects the user's "Keyboard Clicks" setting).
        UIDevice.current.playInputClick()

        swipedWord = nil
        swipeRetry = nil
        // A swipe retracting this key's letter turns shift back on from it.
        pageBeforeTap = page
        let deadKey = pendingDeadKey
        pendingDeadKey = nil
        // Page keys (123 to reach "!") keep the pick's space removable.
        let pickSpace = endsInPickSpace
        switch action {
        case .character, .space, .enter, .backspace: endsInPickSpace = false
        default: break
        }
        switch action {
        case .character, .space, .enter: revertOffer = nil
        default: break
        }
        // Going on past a word put back over its correction keeps it, as an
        // undo always did; backspacing into it first only bars the correction.
        switch action {
        case .character, .space, .enter:
            if let reverted, proxy.documentContextBeforeInput == reverted.before {
                AkkharaCorrector.shared.keep(reverted.word)
            }
            reverted = nil
        case .backspace: reverted = nil
        default: break
        }
        switch action {
        case .space, .enter: settledRevert = nil
        default: break
        }

        // An emoji search takes the typing; page keys still work.
        if let emojiView, emojiView.isSearching {
            switch action {
            case .character(let text):
                emojiView.query += text
                if page == .shift, !isCapsLocked {
                    page = .normal
                    reloadGrid()
                }
                return
            case .space:
                emojiView.query += " "
                return
            case .backspace:
                // One mark at a time, so a Khmer vowel can be retyped.
                emojiView.query = String(String.UnicodeScalarView(emojiView.query.unicodeScalars.dropLast()))
                return
            case .modeChange:
                // Not saved: the language before the search comes back after.
                language = language == .khmer ? .english : .khmer
                page = .normal
                reloadGrid()
                updateShift()
                return
            case .emoji:
                emojiView.setSearching(false)
                return
            case .enter:
                return
            default:
                break
            }
        }

        if handleTeaching(action) { return }

        // A space, return or punctuation mark after Khmer text finishes a run
        // of words; learn them once the key (and any correction) is applied.
        let finishesRun: Bool
        switch action {
        case .space, .enter: finishesRun = true
        case .character(let text): finishesRun = text.allSatisfy(TypingEngine.isBoundary)
        default: finishesRun = false
        }
        let last = (proxy.documentContextBeforeInput ?? "").last
        let endsInKhmer = last.map { !TypingEngine.isBoundary($0) && TypingEngine.containsKhmer(String($0)) } ?? false
        let endsInLatin = last.map { $0.isLetter && !TypingEngine.containsKhmer(String($0)) } ?? false
        defer {
            let signpost = typingSignposter.beginInterval("Learn")
            if finishesRun && endsInKhmer { learnFinishedRun() }
            if finishesRun && endsInLatin { learnFinishedLatinWord() }
            typingSignposter.endInterval("Learn", signpost)
        }

        // Note: iOS does not reliably call textDidChange for edits the keyboard
        // itself makes via the proxy, so every mutating case below refreshes
        // the suggestion bar explicitly.
        switch action {
        case .character(let text):
            if language == .khmer,
               let shortcut = TypingRules.khmerShortcut(text, before: proxy.documentContextBeforeInput ?? "") {
                pendingAutocorrection = nil
                replaceBeforeCursor(scalarCount: shortcut.replacing, with: shortcut.with)
                noteSymbolTyped()
                updateShift()
                updateSuggestions()
                return
            }
            if let deadKey, proxy.documentContextBeforeInput?.last == deadKey,
               let composed = TypingRules.deadKeyComposition(accent: deadKey, letter: text) {
                replaceBeforeCursor(scalarCount: 1, with: composed)
                updateShift()
                updateSuggestions()
                return
            }
            if language == .english, page == .normal || page == .shift,
               ([LatinLayout.deadKey] + LatinLayout.deadKeyAlternates).contains(text) {
                pendingDeadKey = Character(text)
            }
            if pickSpace, SharedStore.autoCorrectionEnabled, Self.autocorrectTriggers.contains(text),
               proxy.documentContextBeforeInput?.last == " " {
                proxy.deleteBackward()
            }
            if Self.autocorrectTriggers.contains(text) {
                settledRevert = nil
                // A dot in an address bar is part of a URL, not the end of a word.
                if proxy.keyboardType == .webSearch {
                    pendingAutocorrection = nil
                    proxy.insertText(text)
                } else {
                    applyAutocorrection(then: text)
                }
            } else if let smart = smartPunctuation(for: text) {
                replaceBeforeCursor(scalarCount: smart.replacing, with: smart.with)
            } else {
                proxy.insertText(text)
                scheduleSettledAutocorrection()
            }
            noteSymbolTyped()
            // An apostrophe goes straight back to the letters (don't), like iOS.
            if typedOnSymbolPage, text == "'" {
                page = .normal
                reloadGrid()
            }
            updateShift()
            updateSuggestions()

        case .space:
            let before = proxy.documentContextBeforeInput ?? ""
            let shortcut = language == .english ? SharedStore.periodShortcutEnabled : SharedStore.khanShortcutEnabled
            if shortcut, TypingRules.isPeriodShortcut(before: before) {
                replaceBeforeCursor(scalarCount: 1, with: TypingRules.periodMark(before: before, khmerKeyboard: language != .english))
                updateSuggestions()
            } else if !applyAutocorrection(then: " ") {
                updateSuggestions()
            }
            if typedOnSymbolPage {
                page = .normal
                reloadGrid()
            }
            updateShift()

        case .enter:
            proxy.insertText("\n")
            updateShift()
            updateSuggestions()

        case .backspace:
            // Backspace only deletes; right after an auto-correction the bar
            // offers the word as typed (revertOffer) to go back to it.
            //
            // A zero-width space (from other keyboards or pasted text) is
            // invisible, so deleting it alone would look like a dead press.
            if (proxy.documentContextBeforeInput ?? "").last == TypingEngine.zeroWidthSpace {
                proxy.deleteBackward()
            }
            proxy.deleteBackward()
            updateShift()
            updateSuggestions()

        case .shift, .unshift:
            // A second tap within the double-tap window locks shift on; any
            // tap on a locked shift releases it.
            let now = CACurrentMediaTime()
            if isCapsLocked {
                page = .normal
                lastShiftTap = 0
            } else if now - lastShiftTap < 0.35 {
                page = .shift
                isCapsLocked = true
                lastShiftTap = 0
            } else {
                page = action == .shift ? .shift : .normal
                lastShiftTap = now
            }
            reloadGrid()

        case .symbols:
            page = .symbol
            reloadGrid()

        case .symbolsShift:
            page = .symbolShift
            reloadGrid()

        case .symbolsUnshift:
            page = .symbol
            reloadGrid()

        case .numberShift:
            page = .number
            reloadGrid()

        case .alphabet:
            if !isSearchingEmoji { closeEmoji() }
            closeClipboard()
            page = .normal
            reloadGrid()
            updateShift()

        case .modeChange:
            language = (language == .khmer) ? .english : .khmer
            SharedStore.keyboardLanguageRaw = language.rawValue
            page = .normal
            reloadGrid()
            updateShift()

        case .emoji:
            showEmoji()

        case .nextKeyboard:
            advanceToNextInputMode()

        case .dismissKeyboard:
            dismissKeyboard()

        case .toggleSplit:
            SharedStore.splitKeyboard.toggle()
            reloadGrid()
        }
    }

    /// Punctuation that ends a word and so, like space, applies iOS-style
    /// auto-correction.
    private static let autocorrectTriggers: Set<String> = [".", ",", "?", "!", ";", ":", "។", "៕"]

    /// Insert `suffix` (space or punctuation), first replacing the typed word
    /// with its pending auto-correction. The correction is skipped when the
    /// bar is behind the document (fast typing outran the lookup), so only
    /// one computed for exactly this text is ever applied. Returns true when
    /// it has already refreshed the bar.
    @discardableResult
    /// The auto-correction for the text `before` the cursor, waiting for the
    /// lookup already running for it to finish; nil when it found none or no
    /// lookup was for this text. The wait is the rest of one lookup's
    /// auto-correction; its bar candidates come after.
    private func settledAutocorrection(for before: String) -> Autocorrection? {
        generationLock.lock(); defer { generationLock.unlock() }
        guard settled?.before != before else { return settled?.correction }
        // Woken by the lookup's early publish, or once the queue has run
        // everything before this marker (no lookup was for this text). The
        // marker's QoS lifts the queue, as a sync wait would.
        var drained = false
        suggestionQueue.async(qos: .userInteractive, flags: .enforceQoS) { [generationLock] in
            generationLock.lock()
            drained = true
            generationLock.broadcast()
            generationLock.unlock()
        }
        let signpost = typingSignposter.beginInterval("Correction wait")
        while settled?.before != before, !drained { generationLock.wait() }
        typingSignposter.endInterval("Correction wait", signpost)
        return settled?.before == before ? settled?.correction : nil
    }

    /// Whether the field is one the keyboard may log text from: full access, and never a
    /// secure, URL, email or number field, nor one that opts out of correction.
    private var fieldAllowsLogging: Bool {
        let proxy = textDocumentProxy
        return hasFullAccess && proxy.isSecureTextEntry != true && fieldAllowsCorrection
            && [.default, .asciiCapable, .twitter, .webSearch].contains(proxy.keyboardType ?? .default)
            && ![.username, .password, .newPassword, .oneTimeCode, .emailAddress, .URL, .creditCardNumber,
                 .telephoneNumber].contains(proxy.textContentType ?? .name)
    }

    /// Record what the user did with a correction (TypingLog), while
    /// "Record corrections" is on. `before` is the text before the cursor
    /// with `typed` in it, as typed.
    private func logCorrection(_ kind: TypingLog.Event.Kind, typed: String, correction: String,
                               before: String, asYouType: Bool = false) {
        // Never a secure, URL, email or number field, nor one that opts out
        // of correction: only text the keyboard would correct anyway.
        guard SharedStore.typingLogEnabled, let url = SharedStore.typingLogURL, fieldAllowsLogging,
              !KhmerAutocorrect.looksSame(typed, correction) else { return }
        let language = !TypingEngine.containsKhmer(correction) ? "latin" : TypingEngine.containsKhmer(typed) ? "km" : "roman"
        var run = TypingEngine.trailingWord(in: before)
        var (one, two) = TypingEngine.previousTwoWords(in: TypingEngine.currentSentence(in: String(before.dropLast(run.count))))
        var offered: [String]?, rank: Int?
        if language == "roman" {
            // The roman word alone, after the Khmer words before it, as the
            // bar ranked it (សួស្ដីsomleng: somleng after សួស្ដី).
            (run, one, two) = engine.composingContext(before: before)
            offered = Array((suggestionBar.displayedSuggestions ?? []).filter { TypingEngine.containsKhmer($0) }.prefix(6))
            rank = offered?.firstIndex(of: correction)
        }
        var event = TypingLog.Event(kind: kind, time: TypingLog.now(), language: language, typed: typed,
                                    correction: correction, run: run, prevOne: one.isEmpty ? "<s>" : one,
                                    prevTwo: two.isEmpty ? "<s>" : two, asYouType: asYouType)
        event.offered = offered
        event.rank = rank
        logQueue.async { TypingLog.append(event, to: url) }
    }

    private func applyAutocorrection(then suffix: String) -> Bool {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        var pending = pendingAutocorrection
        pendingAutocorrection = nil
        revertOffer = nil
        // Typed faster than the bar: the lookup for this text is still
        // running, or its result hasn't reached the main thread yet.
        if pending?.before != before { pending = settledAutocorrection(for: before) }
        guard let pending, before == pending.before,
              AkkharaCorrector.shared.confirmsCorrection(pending.correction, of: pending.word, before: before) else {
            textDocumentProxy.insertText(suffix)
            return false
        }
        // Nothing to go back to when the mend changed nothing visible.
        revertOffer = KhmerAutocorrect.looksSame(pending.word, pending.correction)
            ? nil : (pending.word, pending.correction)
        if let revertOffer {
            rememberApplied(word: revertOffer.word, correction: revertOffer.correction)
        }
        lastApplied = (String(before.dropLast(pending.word.count)) + pending.correction, pending.word)
        logCorrection(.applied, typed: pending.word, correction: pending.correction, before: before)
        // Khmer is written without spaces, so the space that converts a roman
        // word to Khmer only commits it, as on a pinyin keyboard.
        let isRoman = !TypingEngine.containsKhmer(pending.word) && TypingEngine.containsKhmer(pending.correction)
        let inserted = pending.correction + (isRoman && suffix == " " ? "" : suffix)
        let context = pickContext()
        replaceBeforeCursor(scalarCount: pending.word.unicodeScalars.count, with: inserted)
        guard isRoman else { return false }
        learnPick(pending.correction, after: context)
        guard inserted == pending.correction else { return false }
        // Follow the converted word with next-word predictions, as a pick does.
        let sentence = TypingEngine.currentSentence(in: TypingEngine.dropping(pending.word, from: before)) + pending.correction
        scheduleSuggestions { [weak self] _, _ in
            guard let self else { return ([], true, nil) }
            return (self.suggestionProvider.nextWords(prevOne: context.two, prevTwo: pending.correction,
                                                      sentence: sentence), true, nil)
        }
        return true
    }

    /// Smart quotes and dashes for `text`, when the setting is on and the
    /// host field allows them (never in URL, email or password fields).
    private func smartPunctuation(for text: String) -> (replacing: Int, with: String)? {
        let proxy = textDocumentProxy
        guard SharedStore.smartPunctuationEnabled, proxy.isSecureTextEntry != true,
              ![.URL, .emailAddress].contains(proxy.keyboardType ?? .default) else { return nil }
        return TypingRules.smartPunctuation(text, before: proxy.documentContextBeforeInput ?? "",
                                            quotes: proxy.smartQuotesType != .no,
                                            dashes: proxy.smartDashesType != .no)
    }

    /// Arms the return to letters when a character is typed on the English
    /// symbol pages.
    private func noteSymbolTyped() {
        if language == .english, page == .symbol || page == .symbolShift {
            typedOnSymbolPage = true
        }
    }

    /// SHIFT is one-shot: after typing a character it reverts to the normal
    /// page. On the English layout it also turns itself on where iOS would
    /// capitalise (sentence start, per the host field's setting). Caps lock
    /// holds it on.
    private func updateShift() {
        // The diacritic key follows the letter before the cursor.
        if language == .khmer, page == .normal,
           TypingRules.diacriticMark(before: textDocumentProxy.documentContextBeforeInput ?? "") != diacriticMark {
            reloadGrid()
        }
        guard !isCapsLocked, !isSearchingEmoji, page == .normal || page == .shift else { return }
        let proxy = textDocumentProxy
        let wanted = language == .english && SharedStore.autoCapitalizationEnabled
            && TypingRules.autoCapitalizes(before: proxy.documentContextBeforeInput ?? "",
                                           type: proxy.autocapitalizationType ?? .sentences)
        let target: KeyboardPage = wanted ? .shift : .normal
        guard target != page else { return }
        page = target
        reloadGrid()
    }

    /// Opens the Akkhara Keyboard app via its custom URL scheme. Tries the official
    /// `NSExtensionContext.open` first (supported for keyboards on recent iOS),
    /// then falls back to walking the responder chain for the host app's
    /// `UIApplication` — the workaround for `UIApplication.shared` being
    /// unavailable in extensions. UIKit hard-blocks the deprecated `openURL:`
    /// selector, so the fallback must go through
    /// `openURL:options:completionHandler:`.
    ///
    /// ⚠️ App Review risk: the responder-chain fallback reaches the host app's
    /// `UIApplication` from an extension, a pattern App Review has rejected in
    /// other keyboards. If a rejection cites it, delete
    /// `openViaHostApplication(_:)` and both calls to it below — the official
    /// `extensionContext.open` path stays and the button degrades gracefully.
    private func openContainingApp() {
        guard let url = URL(string: "akkhara-keyboard://") else { return }
        if let context = extensionContext {
            context.open(url) { [weak self] success in
                if !success {
                    DispatchQueue.main.async { self?.openViaHostApplication(url) }
                }
            }
        } else {
            openViaHostApplication(url)
        }
    }

    /// The app's page in Settings, where Keyboards › Allow Full Access lives.
    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openViaHostApplication(url)
    }

    private func openViaHostApplication(_ url: URL) {
        // Skip the keyboard's own UIWindowScene (it also answers openURL but
        // silently does nothing from an extension) and go to UIApplication.
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
    }
}

// MARK: - Suggestion bar

extension KeyboardViewController: SuggestionBarViewDelegate {

    func suggestionBarDidChangeSettings(_ bar: SuggestionBarView) {
        updateSuggestions()
    }

    func suggestionBarDidToggleMore(_ bar: SuggestionBarView) {
        updateCoveredViews()
    }

    func suggestionBarDidRequestDismiss(_ bar: SuggestionBarView) {
        dismissKeyboard()
    }

    func suggestionBarDidRequestSettings(_ bar: SuggestionBarView) {
        // Opening the app from a keyboard only works with Full Access.
        if hasFullAccess {
            openContainingApp()
        } else {
            bar.showMessage(SharedStore.localized("Turn on “Allow Full Access” in Settings › General › Keyboard › Keyboards › អក្ខរ-Akkhara to open settings."), onTap: { [weak self] in self?.openAppSettings() })
        }
    }

    func suggestionBar(_ bar: SuggestionBarView, isLearned word: String) -> Bool {
        AkkharaCorrector.shared.isLearned(word)
    }

    func suggestionBar(_ bar: SuggestionBarView, didRequestForget word: String) {
        AkkharaCorrector.shared.forgetLearned([word])
        updateSuggestions()
    }

    func suggestionBar(_ bar: SuggestionBarView, didSelect suggestion: String) {
        if let teach = teaching {
            if suggestion == teach.khmer { acceptTeaching() } else { endTeaching() }
            return
        }
        // A sum's result goes in as offered: no space, nothing learned. A number
        // field wants the amount alone, so there it replaces the sum.
        let context = textDocumentProxy.documentContextBeforeInput ?? ""
        if suggestion == Calculator.suggestion(before: context) {
            if fieldPage != nil, let edit = Calculator.replacement(before: context) {
                replaceBeforeCursor(scalarCount: edit.scalars, with: edit.result)
            } else {
                textDocumentProxy.insertText(suggestion)
            }
            updateSuggestions()
            return
        }
        // Undo an as-you-type fix, and never make it again.
        if let restore = settledRestore(), suggestion == restore.typed {
            if let fix = settledRevert {
                let before = textDocumentProxy.documentContextBeforeInput ?? ""
                logCorrection(.undone, typed: fix.word, correction: fix.correction,
                              before: String(before.dropLast(restore.corrected.count)) + restore.typed, asYouType: true)
            }
            replaceBeforeCursor(scalarCount: restore.corrected.unicodeScalars.count, with: restore.typed)
            AkkharaCorrector.shared.keep(restore.typed)
            settledRevert = nil
            updateSuggestions()
            return
        }
        // Keeping the typed word over its correction teaches it, as on iOS.
        if let pending = pendingAutocorrection, suggestion == pending.word {
            suggestion.split(separator: " ").forEach { AkkharaCorrector.shared.keep(String($0)) }
            logCorrection(.declined, typed: pending.word, correction: pending.correction,
                          before: textDocumentProxy.documentContextBeforeInput ?? "")
        } else if !suggestionsAreNextWords {
            // A word picked for the one typed, not a completion of it.
            let before = textDocumentProxy.documentContextBeforeInput ?? ""
            let typed = engine.replacementWord(before: before, suggestion: suggestion)
            // A roman word's Khmer counts even as the one space would commit:
            // the ranker's first pick was right.
            let romanPick = !TypingEngine.containsKhmer(typed) && TypingEngine.containsKhmer(suggestion)
            if !typed.isEmpty, !suggestion.hasPrefix(typed), romanPick || suggestion != pendingAutocorrection?.correction,
               settledRestore()?.typed != suggestion, revertCandidate(for: composingContextAtCursor().word)?.word != suggestion {
                logCorrection(.picked, typed: typed, correction: suggestion, before: before)
            }
        }
        // Picking a word for a misspelling teaches the keyboard to correct
        // it that way (tesy → test); for a real word, picking the same word
        // twice does (Its → It's), and so does recasing it (ios → iOS). Not
        // a completion of the typed letters (tes → test), which is a word
        // unfinished, not misspelled.
        if !suggestionsAreNextWords, learnsFromTyping, !TypingEngine.containsKhmer(suggestion) {
            let context = composingContextAtCursor()
            let typed = context.word, lower = typed.lowercased(), picked = suggestion.lowercased()
            if typed.count > 1, !TypingEngine.containsKhmer(typed), typed.allSatisfy({ $0.isLetter || $0 == "'" }),
               suggestion != typed, picked == lower || !picked.hasPrefix(lower), EmojiCatalog.byText[suggestion] == nil {
                // A word kept before (and so spell-checked as fine) counts as
                // a misspelling: picking something else for it takes the keep back.
                let isMisspelled = AkkharaCorrector.shared.isKept(typed)
                    || suggestionProvider.isMisspelled(typed, prevOne: context.prevOne, prevTwo: context.prevTwo)
                AkkharaCorrector.shared.learnCorrection(of: typed, as: suggestion, isRealWord: !isMisspelled)
            }
        }
        // Picking Khmer for a roman word teaches the keyboard that spelling.
        if !suggestionsAreNextWords, SharedStore.romanCorrectionEnabled, TypingEngine.containsKhmer(suggestion) {
            let word = engine.replacementWord(
                before: (textDocumentProxy.documentContextBeforeInput ?? "") + cursorWordTail(), suggestion: suggestion)
            if !TypingEngine.containsKhmer(word) {
                AkkharaCorrector.shared.learn(roman: word, khmer: suggestion)
            }
        }
        // The quoted word and its correction stand for the auto-correction's
        // span, which for Khmer can reach past the composing segment.
        var pending = pendingAutocorrection.map { (word: $0.word, correction: $0.correction) }
        var isRevert = false
        if let revert = revertCandidate(for: composingContextAtCursor().word), suggestion == revert.word {
            appliedHistory.removeAll { $0.correction == revert.correction }
            isRevert = true
            // Only this correction was wrong, as far as we know yet: ot → it
            // undone may still be ot → to (applyAutocorrection keeps the
            // word if the user goes on with it).
            AkkharaCorrector.shared.reject(revert.correction, of: revert.word)
            let before = textDocumentProxy.documentContextBeforeInput ?? ""
            logCorrection(.undone, typed: revert.word, correction: revert.correction,
                          before: String(before.dropLast(revert.correction.count)) + revert.word)
            pending = (word: revert.correction, correction: revert.word)
        }
        revertOffer = nil
        var replacing = suggestion == pending?.word || suggestion == pending?.correction ? pending?.word : nil
        // The word with ៗ stands for the doubled word before the cursor.
        if replacing == nil, !suggestionsAreNextWords, SharedStore.khmerRepeatEnabled, suggestion.hasSuffix("ៗ") {
            let before = textDocumentProxy.documentContextBeforeInput ?? ""
            let context = engine.composingContext(before: before)
            replacing = TypingRules.repeatedKhmerWord(
                before: before, word: String(suggestion.dropLast()), previous: context.prevTwo, typed: context.word)?
                .span
        }
        // A runner-up of a swipe stands in for the swiped word (and its space).
        if let swiped = swipedWord {
            swipedWord = nil
            swipeRetry = nil
            if let logged = loggedSwipe, let url = SharedStore.swipeLogURL {
                var event = SwipeLog.Event(kind: .picked, id: logged.id, time: SwipeLog.now())
                event.picked = suggestion
                event.rank = logged.words.firstIndex(of: suggestion)
                logQueue.async { SwipeLog.append(event, to: url) }
            }
            loggedSwipe = nil
            let before = textDocumentProxy.documentContextBeforeInput ?? ""
            if let span = [swiped + " ", swiped].first(where: before.hasSuffix) {
                replacing = span
                suggestionsAreNextWords = false
            }
        }
        commit(suggestion: suggestion, replacing: replacing)
        if isRevert { reverted = (textDocumentProxy.documentContextBeforeInput ?? "", suggestion) }
    }

    func suggestionBarDidPasteClipboard(_ bar: SuggestionBarView) {
        bar.pasteOffer = nil
        Self.inlineDismissed = true
        let pasteboard = UIPasteboard.general
        guard let text = pasteboard.string ?? pasteboard.url?.absoluteString, !text.isEmpty else { return }
        UIDevice.current.playInputClick()
        saveToClipboardHistory(text, change: pasteboard.changeCount)
        insertPasted(text)
    }

    /// Reading the pasteboard shows iOS's "Allow Paste" alert, and while it is
    /// up the host field loses its input session: text inserted as the read
    /// returns is silently dropped. So check the text before the cursor and
    /// retry for a moment until the field takes it. The check also runs before
    /// each retry, so a host that reports the change late doesn't get it twice;
    /// one that reports no context counts as landed once it has text.
    private func insertPasted(_ text: String, attempt: Int = 0) {
        let tail = String(text.suffix(16))
        func landed() -> Bool {
            let proxy = textDocumentProxy
            guard proxy.hasText else { return false }
            return proxy.documentContextBeforeInput.map { $0.hasSuffix(tail) } ?? true
        }
        if attempt > 0 && landed() {
            DictationLink.log("K", "insert landed after \(attempt) attempts")
            return finishPaste()
        }
        DictationLink.log("K", "insert attempt \(attempt): hasText \(textDocumentProxy.hasText), before cursor ends \(String((textDocumentProxy.documentContextBeforeInput ?? "").suffix(8)))")
        textDocumentProxy.insertText(text)
        // Never trust the proxy right after inserting: it echoes the text even
        // when the host drops it as its input session resumes, so recheck later.
        if attempt >= 10 { return finishPaste() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.insertPasted(text, attempt: attempt + 1)
        }
    }

    private func finishPaste() {
        updateShift()
        updateSuggestions()
    }

    /// Apply a picked candidate to the document (bar taps and swipes).
    // MARK: - Teaching a roman word

    func suggestionBarDidRequestTeach(_ bar: SuggestionBarView) {
        let word = composingContextAtCursor().word
        guard teaching == nil, emojiView == nil, !word.isEmpty,
              word.allSatisfy({ ($0.isASCII && $0.isLetter) || $0 == "'" || $0 == "’" }) else { return }
        teaching = (word.lowercased(), "")
        languageBeforeTeaching = language
        language = .khmer
        page = .normal
        reloadGrid()
        showTeaching()
    }

    private func showTeaching() {
        guard let teach = teaching else { return }
        if teach.khmer.isEmpty {
            suggestionBar.showMessage(String(format: SharedStore.localized("Type the Khmer for “%@”"), teach.roman),
                                      onTap: { [weak self] in self?.endTeaching() })
        } else {
            // Like an auto-correction: the roman word to keep, then the Khmer to use.
            suggestionBar.setSuggestions([teach.roman, teach.khmer], highlighting: teach.khmer, quoting: teach.roman)
        }
    }

    /// While teaching, letters build the Khmer word instead of entering the
    /// document; Space or Return accepts it, and Backspace on nothing cancels.
    /// Returns whether the key was taken.
    private func handleTeaching(_ action: KeyAction) -> Bool {
        guard let teach = teaching else { return false }
        switch action {
        case .character(let text):
            teaching?.khmer += text
            if page == .shift, !isCapsLocked {
                page = .normal
                reloadGrid()
            }
        case .backspace:
            if teach.khmer.isEmpty { endTeaching(); return true }
            // One mark at a time, so a Khmer vowel can be retyped.
            teaching?.khmer = String(String.UnicodeScalarView(teach.khmer.unicodeScalars.dropLast()))
        case .space, .enter:
            acceptTeaching()
            return true
        case .modeChange:
            language = language == .khmer ? .english : .khmer
            page = .normal
            reloadGrid()
            return true
        case .emoji:
            endTeaching()
            return false
        default:
            return false
        }
        showTeaching()
        return true
    }

    /// Replace the roman word with the Khmer typed for it and remember the pair.
    private func acceptTeaching() {
        guard let teach = teaching else { return }
        leaveTeaching()
        let word = composingContextAtCursor().word
        guard !teach.khmer.isEmpty, word.lowercased() == teach.roman else { return updateSuggestions() }
        AkkharaCorrector.shared.teach(roman: teach.roman, khmer: teach.khmer)
        suggestionsAreNextWords = false
        commit(suggestion: teach.khmer)
    }

    private func endTeaching() {
        leaveTeaching()
        updateSuggestions()
    }

    private func leaveTeaching() {
        teaching = nil
        guard let before = languageBeforeTeaching else { return }
        languageBeforeTeaching = nil
        language = before
        page = .normal
        reloadGrid()
        updateShift()
    }

    /// `replacing` overrides the text replaced, which is otherwise the
    /// composing word.
    private func commit(suggestion: String, replacing: String? = nil, followWithPredictions: Bool = true, spaceAfter: Bool = true) {
        // A pick for a word the cursor is inside replaces all of it: the
        // cursor first moves to its end, as there is no forward delete.
        let tail = suggestionsAreNextWords || replacing != nil ? "" : cursorWordTail()
        guard !tail.isEmpty else {
            return finishCommit(suggestion: suggestion, replacing: replacing,
                                followWithPredictions: followWithPredictions, spaceAfter: spaceAfter)
        }
        textDocumentProxy.adjustTextPosition(byCharacterOffset: tail.utf16.count)
        awaitCursor(past: tail) { [weak self] moved in
            guard let self else { return }
            // The host never moved: replacing now would cut the wrong text.
            guard moved else { return self.updateSuggestions() }
            self.finishCommit(suggestion: suggestion, replacing: nil,
                              followWithPredictions: followWithPredictions, spaceAfter: spaceAfter)
        }
    }

    /// Run `then` once the proxy shows the cursor past `tail` (it follows
    /// adjustTextPosition late), or with false after about a third of a second.
    private func awaitCursor(past tail: String, attempt: Int = 0, then: @escaping (Bool) -> Void) {
        let proxy = textDocumentProxy
        let moved = proxy.documentContextBeforeInput?.hasSuffix(tail) == true
            && proxy.documentContextAfterInput?.hasPrefix(tail) != true
        if moved || attempt >= 10 { return then(moved) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            self?.awaitCursor(past: tail, attempt: attempt + 1, then: then)
        }
    }

    private func finishCommit(suggestion: String, replacing: String?, followWithPredictions: Bool, spaceAfter: Bool = true) {
        // Replace the word currently being composed (the trailing segment of a
        // spaceless Khmer run, or the whitespace-delimited word) with the
        // chosen candidate. Khmer is written without spaces, so only Latin
        // candidates get the Android-style trailing space.
        let proxy = textDocumentProxy
        let isKhmerPick = TypingEngine.containsKhmer(suggestion)
        // Next-word predictions replace nothing; other picks replace the
        // composing word.
        let word = suggestionsAreNextWords ? nil
            : engine.replacementWord(before: proxy.documentContextBeforeInput ?? "",
                                     suggestion: suggestion, replacing: replacing)
        // Khmer words are joined with nothing between them. Upstream put a
        // zero-width space before predicted words, but it cost an invisible
        // backspace and broke search; text engines segment Khmer themselves.
        // An emoji stands in for the word it was offered for, spaced like it.
        // A word already followed by whitespace (cursor placed on it) needs no second one.
        let spaceFollows = proxy.documentContextAfterInput?.first?.isWhitespace == true
        let spaced = spaceAfter && !spaceFollows
            && (EmojiCatalog.byText[suggestion] != nil ? !TypingEngine.containsKhmer(word ?? "") : !isKhmerPick)
        let insertion = spaced ? suggestion + " " : suggestion
        // The words the pick follows, read before the text changes: they
        // teach the keyboard, and with the pick they seed the predictions
        // that follow — exactly, rather than re-segmenting the joined run.
        let context = pickContext()
        let sentence = TypingEngine.currentSentence(in: TypingEngine.dropping(word ?? "", from: proxy.documentContextBeforeInput ?? ""))
            + suggestion
        if isKhmerPick { learnPick(suggestion, after: context) }
        // A Latin word picked from the bar is a finished word too ("this is": two).
        if !isKhmerPick, learnsFromTyping, EmojiCatalog.byText[suggestion] == nil,
           suggestion.allSatisfy({ $0.isLetter || $0 == "'" || $0 == " " }) {
            let before = proxy.documentContextBeforeInput ?? ""
            engine.learnLatin(suggestion.split(separator: " ").map(String.init), after: before.dropLast(word?.count ?? 0))
        }
        if let word {
            // Replace the composing word (scalar-accurate for Khmer clusters).
            replaceBeforeCursor(scalarCount: word.unicodeScalars.count, with: insertion)
        } else {
            proxy.insertText(insertion)
        }
        endsInPickSpace = spaced
        updateShift()
        guard followWithPredictions else { return }
        if isKhmerPick {
            // Follow the committed word with next-word predictions.
            scheduleSuggestions { [weak self] _, _ in
                guard let self else { return ([], true, nil) }
                return (self.suggestionProvider.nextWords(prevOne: context.two, prevTwo: suggestion,
                                                          sentence: sentence), true, nil)
            }
        } else {
            updateSuggestions()
        }
    }
}

// MARK: - Emoji

extension KeyboardViewController: EmojiViewDelegate {

    private func showEmoji() {
        guard emojiView == nil else { return }
        closeClipboard()
        let theme = self.theme
        let alphabet = KeyButton(key: Key(label: language == .khmer ? "កខគ" : "ABC", action: .alphabet,
                                          isSpecial: true, fontScale: 0.7), theme: theme)
        let backspace = KeyButton(key: Key(label: "", action: .backspace, icon: "delete.left",
                                           isSpecial: true, isRepeatable: true), theme: theme)
        alphabet.delegate = self
        backspace.delegate = self
        alphabet.isPlain = true
        backspace.isPlain = true
        let emoji = EmojiView(theme: theme, alphabetKey: alphabet, backspaceKey: backspace)
        emoji.delegate = self
        emoji.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emoji)
        let bottom = emoji.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        NSLayoutConstraint.activate([
            emoji.topAnchor.constraint(equalTo: view.topAnchor),
            emoji.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emoji.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottom
        ])
        emojiView = emoji
        emojiBottom = bottom
        heightConstraint?.constant = preferredKeyboardHeight
        updateCoveredViews()
    }

    private func closeEmoji() {
        guard let emoji = emojiView else { return }
        emojiView = nil
        emojiBottom = nil
        emoji.removeFromSuperview()
        if emoji.isSearching { applyEmojiSearchState() }
        heightConstraint?.constant = preferredKeyboardHeight
        updateCoveredViews()
    }

    /// Overlays are clear on iOS 27 so the system glass shows through, so the
    /// views they cover are hidden instead of painted over.
    private func updateCoveredViews() {
        guard let keyboardView, let suggestionBar else { return }
        keyboardView.isHidden = clipboardView != nil || colorEditorView != nil || (emojiView != nil && !isSearchingEmoji)
            || suggestionBar.isShowingMore || (dictationPanel != nil && dictationEdit == nil)
        suggestionBar.isHidden = emojiView != nil || (dictationPanel != nil && dictationEdit == nil)
        dictationPanel?.isHidden = dictationEdit != nil
    }

    func emojiView(_ view: EmojiView, didPick emoji: String) {
        UIDevice.current.playInputClick()
        textDocumentProxy.insertText(emoji)
        updateSuggestions()
    }

    func emojiViewDidChangeSearching(_ view: EmojiView) {
        applyEmojiSearchState()
    }

    /// Show the keys under the search row (in English) while searching, or
    /// cover them with the panel again.
    private func applyEmojiSearchState() {
        dragDeleted = nil
        let searching = isSearchingEmoji
        if searching {
            languageBeforeEmojiSearch = language
            language = .english
        } else if let previous = languageBeforeEmojiSearch {
            language = previous
            languageBeforeEmojiSearch = nil
        }
        page = .normal
        if let emojiView {
            emojiBottom?.isActive = false
            emojiBottom = emojiView.bottomAnchor.constraint(equalTo: searching ? keyboardView.topAnchor : view.bottomAnchor)
            emojiBottom?.isActive = true
            // Key popups are subviews of the key grid and rise above its top
            // edge, so the grid has to be in front of the results the search
            // row shows — but behind the panel when it covers the keys.
            view.bringSubviewToFront(searching ? keyboardView as UIView : emojiView)
        }
        updateCoveredViews()
        barHeightConstraint.constant = barHeight
        heightConstraint?.constant = preferredKeyboardHeight
        reloadGrid()
        updateShift()
    }
}

// MARK: - Clipboard history

extension KeyboardViewController: ClipboardViewDelegate, ColorEditorViewDelegate {

    /// The pasteboard change whose text the history already holds, so opening
    /// the panel reads (and makes iOS ask) only for a newer copy. Kept across
    /// launches of the extension.
    private static let savedClipboardChangeKey = "savedClipboardChange"
    private static var savedClipboardChange: Int {
        get { UserDefaults.standard.object(forKey: savedClipboardChangeKey) as? Int ?? -1 }
        set { UserDefaults.standard.set(newValue, forKey: savedClipboardChangeKey) }
    }

    private var keepsClipboardHistory: Bool { hasFullAccess && SharedStore.clipboardHistoryEnabled }

    /// A copy made while the keyboard is up: the text still selected in the
    /// field is what was copied, and reading it, unlike the pasteboard,
    /// doesn't make iOS ask. A cut leaves no selection; the panel picks
    /// that up from the pasteboard when it opens.
    private func watchForCopies() {
        copyWatch?.invalidate()
        copyWatch = nil
        guard hasFullAccess else { return }
        var lastSeen = UIPasteboard.general.changeCount
        copyWatch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            let change = UIPasteboard.general.changeCount
            guard change != lastSeen, let self else { return }
            lastSeen = change
            self.offerClipboardIfNew()
            if self.keepsClipboardHistory,
               let selected = self.textDocumentProxy.selectedText, !selected.isEmpty {
                self.saveToClipboardHistory(selected, change: change)
            }
        }
    }

    /// Marks password managers put on what they copy, asking clipboard
    /// managers not to keep it (nspasteboard.org). Checking the types doesn't
    /// make iOS ask.
    private static let privatePasteboardTypes = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]

    /// Fields whose text is a secret: never kept, even when not secure-entry.
    private static let secretContentTypes: Set<UITextContentType> = [
        .password, .newPassword, .oneTimeCode, .creditCardNumber
    ]

    private func saveToClipboardHistory(_ text: String, change: Int) {
        guard keepsClipboardHistory else { return }
        Self.savedClipboardChange = change
        guard !UIPasteboard.general.contains(pasteboardTypes: Self.privatePasteboardTypes),
              !(textDocumentProxy.isSecureTextEntry ?? false),
              !(textDocumentProxy.textContentType.map { Self.secretContentTypes.contains($0) } ?? false)
        else { return }
        SharedStore.clipboardItems = ClipboardHistory.adding(text, to: SharedStore.clipboardItems)
        clipboardView?.reload()
    }

    func suggestionBarDidRequestDictation(_ bar: SuggestionBarView) {
        // The mic toggles: tapped while listening, it finishes like ✓.
        if let panel = dictationPanel {
            if DictationLink.state == .listening, !panel.isReviewing { finishDictation() }
            return
        }
        // Mid-typing, a mic tap is almost always a miss aimed at the top row: starting dictation
        // would switch to the app, so ignore it.
        guard Date().timeIntervalSince(lastKeyTapAt) > 0.6 else {
            return DictationLink.log("K", "mic tapped while typing, ignored")
        }
        if DictationLink.isAlive {
            // The app is already holding the microphone: dictate right here.
            DictationLink.send(.start)
            dictationGraceUntil = Date().addingTimeInterval(4)
            showDictationPanel()
        } else if let url = URL(string: "akkhara-keyboard://dictate") {
            DictationLink.host = hostBundleID().map { ($0, Date()) }
            // A keyboard can't record: the app starts listening and keeps doing so after you switch back.
            openViaHostApplication(url)
        }
    }

    /// The app this keyboard is typing in. iOS 26.4 stopped telling keyboards, but the extension's
    /// private XPC connection still runs to the host's process, and that process's file is in its .app.
    private func hostBundleID() -> String? {
        let get = NSSelectorFromString("_auxiliaryConnection")
        guard let context = extensionContext as? NSObject, context.responds(to: get),
              let connection = context.perform(get)?.takeUnretainedValue() as? NSXPCConnection else {
            DictationLink.log("K", "host: no connection")
            return nil
        }
        // libproc isn't in the iOS SDK headers, but the symbol is in libSystem.
        typealias PidPath = @convention(c) (Int32, UnsafeMutablePointer<CChar>, UInt32) -> Int32
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_pidpath")
            .map { unsafeBitCast($0, to: PidPath.self)(connection.processIdentifier, &buffer, UInt32(buffer.count)) } ?? 0
        let path = length > 0 ? String(cString: buffer) : ""
        let bundle = path.range(of: ".app/").flatMap { Bundle(path: String(path[..<$0.lowerBound]) + ".app")?.bundleIdentifier }
        let signer = Self.signingIdentifier(of: connection)
        DictationLink.log("K", "host: pid \(connection.processIdentifier) path \(path.isEmpty ? "unreadable" : path) bundle \(bundle ?? "nil") signer \(signer ?? "nil")")
        return bundle ?? signer
    }

    /// The host's code-signing identifier, which for an App Store app is its bundle ID: asked of the
    /// kernel by audit token, for when the sandbox won't show the host's file path.
    private static func signingIdentifier(of connection: NSXPCConnection) -> String? {
        let get = NSSelectorFromString("auditToken")
        let library = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT: Security is already loaded
        guard connection.responds(to: get),
              let create = dlsym(library, "SecTaskCreateWithAuditToken"),
              let copy = dlsym(library, "SecTaskCopySigningIdentifier") else { return nil }
        typealias Token = @convention(c) (NSObject, Selector) -> audit_token_t
        typealias Create = @convention(c) (CFAllocator?, audit_token_t) -> Unmanaged<CFTypeRef>?
        typealias Copy = @convention(c) (CFTypeRef, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFString>?
        let token = unsafeBitCast(connection.method(for: get), to: Token.self)(connection, get)
        guard let task = unsafeBitCast(create, to: Create.self)(nil, token)?.takeRetainedValue() else { return nil }
        return unsafeBitCast(copy, to: Copy.self)(task, nil)?.takeRetainedValue() as String?
    }

    func suggestionBarDidRequestClipboard(_ bar: SuggestionBarView) {
        if clipboardView != nil { return closeClipboard() }
        guard hasFullAccess else {
            return bar.showMessage(SharedStore.localized("Turn on “Allow Full Access” in Settings › General › Keyboard › Keyboards › អក្ខរ-Akkhara to keep what you copy."),
                                   onTap: { [weak self] in self?.openAppSettings() })
        }
        closeEmoji()
        let alphabet = KeyButton(key: Key(label: language == .khmer ? "កខគ" : "ABC", action: .alphabet,
                                          isSpecial: true, fontScale: 0.7), theme: theme)
        alphabet.delegate = self
        alphabet.isPlain = true
        let panel = ClipboardView(theme: theme, alphabetKey: alphabet,
                                  hint: SharedStore.localized("To stop “Allow Paste” asking: Settings › អក្ខរ-Akkhara › Paste from Other Apps › Allow"))
        panel.delegate = self
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: suggestionBar.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        clipboardView = panel
        updateCoveredViews()
        // Something copied since the history last saw the pasteboard, such as
        // in another app: read it now. The user asked for the clipboard, so
        // iOS's "Allow Paste" question comes when expected.
        let pasteboard = UIPasteboard.general
        if pasteboard.changeCount != Self.savedClipboardChange, pasteboard.hasStrings,
           let text = pasteboard.string {
            saveToClipboardHistory(text, change: pasteboard.changeCount)
        }
    }

    /// Closes the clipboard panel and, with it, the colour editor: every place that
    /// dismisses one dismisses the other.
    private func closeClipboard() {
        clipboardView?.removeFromSuperview()
        clipboardView = nil
        colorEditorView?.removeFromSuperview()
        colorEditorView = nil
        updateCoveredViews()
    }

    func suggestionBarDidRequestColors(_ bar: SuggestionBarView) {
        if colorEditorView != nil { return closeClipboard() }
        closeEmoji()
        closeClipboard()
        let panel = ColorEditorView(base: baseTheme)
        panel.delegate = self
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: suggestionBar.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        colorEditorView = panel
        updateCoveredViews()
    }

    /// Done: back to the keys, repainted in what was chosen.
    func colorEditorDidFinish(_ view: ColorEditorView) {
        closeClipboard()
        rebuildIfAppearanceChanged()
    }

    func clipboardView(_ view: ClipboardView, didPick text: String) {
        UIDevice.current.playInputClick()
        closeClipboard()
        insertPasted(text)
    }

    func clipboardViewDidRequestSettings(_ view: ClipboardView) {
        openAppSettings()
    }
}
