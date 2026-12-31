//
//  SharedStore.swift
//  AkkharaKeyboardExtension
//
//  Settings and user data shared between the container app and the keyboard
//  extension through the App Group. The iOS counterpart of the Android
//  KeyboardPreferences + the custom-mapping Realm records.
//
//  NOTE: an identical copy lives in AkkharaKeyboard/SharedStore.swift
//  (each target's synchronized folder needs its own file) — keep them in sync.
//  Sharing only works once BOTH targets have the App Groups capability with
//  the group ID below (Signing & Capabilities in Xcode).
//

import Foundation

/// A user-defined romanisation → Khmer word pair (Android's custom=true Ngram).
struct CustomMapping: Codable, Equatable, Identifiable {
    let khmer: String
    let roman: String

    var id: String { khmer + "|" + roman }
}

enum SharedStore {

    /// App Group shared by the container app and the keyboard extension
    /// (must match the App Groups capability on BOTH targets). A sideloaded
    /// build is signed with it renamed for the signer's team (AltStore and
    /// SideStore append the team ID); AltStore lists the new name under
    /// ALTAppGroups, SideStore only in the provisioning profile it embeds.
    static let appGroupID = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String])?.first
        ?? embeddedAppGroups(Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"))
            .first { $0.hasPrefix(baseAppGroupID) }
        ?? baseAppGroupID
    static let baseAppGroupID = "group.com.forcefidele.akkhara-keyboard"

    /// The App Groups a provisioning profile grants: its plist sits in the
    /// clear inside the signature. Empty without a profile (App Store builds).
    static func embeddedAppGroups(_ url: URL?) -> [String] {
        guard let url, let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let profile = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound],
                                                                         format: nil) as? [String: Any],
              let entitlements = profile["Entitlements"] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    static let defaults = UserDefaults(suiteName: appGroupID)

    /// Mark directories, since atomic replacement can clear an individual file's flag.
    /// iOS ultimately controls backups, including preferences and App Group data.
    static func excludePrivateDataFromBackup() {
        let fm = FileManager.default
        var directories = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        if let library = fm.urls(for: .libraryDirectory, in: .userDomainMask).first {
            directories.append(library.appendingPathComponent("Preferences"))
        }
        if let group = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            directories.append(group)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        for var directory in directories {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try? directory.setResourceValues(values)
        }
    }

    // Preference keys (named after the Android KeyboardPreferences equivalents).
    private static let romanCorrectionKey = "key_rm_correction_mode"
    private static let khmerRepeatKey = "key_km_repeat_sign"
    /// The old English on/off switch, read only to seed `latinLanguages`.
    private static let englishCorrectionKey = "key_en_correction_mode"
    private static let customMappingsKey = "key_custom_mappings"
    private static let customMappingsVersionKey = "key_custom_mappings_version"

    /// Roman → Khmer suggestions for Latin input (default on).
    static var romanCorrectionEnabled: Bool {
        get { defaults?.object(forKey: romanCorrectionKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: romanCorrectionKey) }
    }

    /// A Khmer word typed twice is offered as the word with ៗ (default on).
    static var khmerRepeatEnabled: Bool {
        get { defaults?.object(forKey: khmerRepeatKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: khmerRepeatKey) }
    }

    /// A dot on Khmer keys whose hold popup has more than the shift
    /// character (default on).
    static var holdDotsEnabled: Bool {
        get { defaults?.object(forKey: holdDotsKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: holdDotsKey) }
    }
    private static let holdDotsKey = "key_km_hold_dots"

    /// Flicking a consonant up types its subscript (default on).
    static var subscriptFlicksEnabled: Bool {
        get { defaults?.object(forKey: subscriptFlicksKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: subscriptFlicksKey) }
    }
    private static let subscriptFlicksKey = "key_km_subscript_flicks"

    /// A light tap from the phone on each key press. Off by default; the
    /// keyboard needs Full Access for it.
    static var keyVibrationEnabled: Bool {
        get { defaults?.bool(forKey: keyVibrationKey) ?? false }
        set { defaults?.set(newValue, forKey: keyVibrationKey) }
    }
    private static let keyVibrationKey = "key_key_vibration"

    /// Where the app and keyboard keep the crash reports iOS gives them (CrashReports).
    static var crashReportsURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("crash-reports", isDirectory: true)
    }

    /// The iPad keyboard in two halves; held hide key toggles it.
    static var splitKeyboard: Bool {
        get { defaults?.bool(forKey: "key_split_keyboard") ?? false }
        set { defaults?.set(newValue, forKey: "key_split_keyboard") }
    }

    /// The key colour the user picked, as 0xRRGGBB; nil keeps the system look.
    static var themeKeyColor: Int? {
        get { defaults?.object(forKey: themeKeyColorKey) as? Int }
        set {
            if let newValue { defaults?.set(newValue, forKey: themeKeyColorKey) } else { defaults?.removeObject(forKey: themeKeyColorKey) }
        }
    }
    private static let themeKeyColorKey = "key_theme_key_color"

    /// The keyboard background colour the user picked, as 0xRRGGBB; nil keeps the system look.
    static var plateColor: Int? {
        get { defaults?.object(forKey: plateColorKey) as? Int }
        set {
            if let newValue { defaults?.set(newValue, forKey: plateColorKey) } else { defaults?.removeObject(forKey: plateColorKey) }
        }
    }
    private static let plateColorKey = "key_plate_color"

    /// The photo behind the keys: a JPEG the app writes into the App Group container.
    static var backgroundImageURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("keyboard-background.jpg")
    }

    /// The photo's average colour (0xRRGGBB), which the text over it follows; nil when no
    /// photo is set, so it is also the "has a photo" flag.
    static var backgroundImageColor: Int? {
        get { defaults?.object(forKey: backgroundImageColorKey) as? Int }
        set {
            if let newValue { defaults?.set(newValue, forKey: backgroundImageColorKey) } else { defaults?.removeObject(forKey: backgroundImageColorKey) }
        }
    }
    private static let backgroundImageColorKey = "key_background_image_color"

    /// Changes with every photo chosen, so the keyboard knows to reload it.
    static var backgroundImageStamp: Int {
        get { defaults?.integer(forKey: backgroundImageStampKey) ?? 0 }
        set { defaults?.set(newValue, forKey: backgroundImageStampKey) }
    }
    private static let backgroundImageStampKey = "key_background_image_stamp"

    /// A second background colour (0xRRGGBB): the plate colour fades into it from top to bottom.
    static var plateColor2: Int? {
        get { defaults?.object(forKey: plateColor2Key) as? Int }
        set {
            if let newValue { defaults?.set(newValue, forKey: plateColor2Key) } else { defaults?.removeObject(forKey: plateColor2Key) }
        }
    }
    private static let plateColor2Key = "key_plate_color_2"

    /// How the keys are drawn: filled, letting the background through, or outlined (`KeyStyle`'s raw value).
    static var keyStyle: KeyStyle {
        get { KeyStyle(rawValue: defaults?.integer(forKey: keyStyleKey) ?? 0) ?? .solid }
        set { defaults?.set(newValue.rawValue, forKey: keyStyleKey) }
    }
    private static let keyStyleKey = "key_style"

    /// The languages the Latin layout suggests and corrects in, in the
    /// user's order: the first leads when nothing typed says otherwise.
    /// Empty leaves the layout to roman→Khmer alone. Until the user picks,
    /// English follows the old English switch (default on), and French is
    /// added when the device lists French among its languages.
    static var latinLanguages: [LatinLanguage] {
        get {
            defaults?.synchronize()
            if let codes = defaults?.stringArray(forKey: latinLanguagesKey) {
                return codes.compactMap(LatinLanguage.init(rawValue:))
            }
            var languages: [LatinLanguage] = []
            if defaults?.object(forKey: englishCorrectionKey) as? Bool ?? true { languages.append(.english) }
            if Locale.preferredLanguages.contains(where: { $0.hasPrefix("fr") }) { languages.append(.french) }
            return languages
        }
        set {
            defaults?.set(newValue.map(\.rawValue), forKey: latinLanguagesKey)
            defaults?.synchronize()
        }
    }
    private static let latinLanguagesKey = "key_latin_languages"

    /// iOS-style auto-correction: space or punctuation replaces a misspelled
    /// English word with the highlighted correction, and space or ។ replaces
    /// a Khmer word the dictionary can't read with the one clear correction
    /// one typo away (KhmerAutocorrect). With Roman → Khmer on, space also
    /// converts a roman word to its one clear Khmer spelling, like a pinyin
    /// keyboard. Default on, as on iOS.
    static var autoCorrectionEnabled: Bool {
        get { merged(autoCorrectionKey, legacy: legacyKhmerAutoCorrectionKey) }
        set { setMerged(newValue, autoCorrectionKey, legacy: legacyKhmerAutoCorrectionKey) }
    }
    private static let autoCorrectionKey = "key_auto_correction"
    /// Khmer auto-correction once had its own toggle.
    private static let legacyKhmerAutoCorrectionKey = "key_khmer_auto_correction"

    /// What judges a correctly spelled English word against its sentence
    /// (I came form the office → from): the dictionary's n-gram counts or
    /// the neural language model (AkkharaKit/NeuralLM, default).
    static var realWordModel: RealWordModel {
        get {
            defaults?.synchronize()
            return defaults?.string(forKey: realWordModelKey).flatMap(RealWordModel.init(rawValue:)) ?? .neural
        }
        set {
            defaults?.set(newValue.rawValue, forKey: realWordModelKey)
            defaults?.synchronize()
        }
    }
    private static let realWordModelKey = "key_real_word_model"

    /// iOS's "." shortcut: a double space on the English layout types a
    /// period and a space (default on, as on iOS).
    static var periodShortcutEnabled: Bool {
        get { defaults?.object(forKey: periodShortcutKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: periodShortcutKey) }
    }
    private static let periodShortcutKey = "key_period_shortcut"

    /// The Khmer "." shortcut: a double space on the Khmer layout types a
    /// khan and a space (default on, like the "." shortcut).
    static var khanShortcutEnabled: Bool {
        get { defaults?.object(forKey: khanShortcutKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: khanShortcutKey) }
    }
    private static let khanShortcutKey = "key_khan_shortcut"

    /// iOS's Smart Punctuation: curly quotes and "--" → "—" as you type
    /// (default on, as on iOS).
    static var smartPunctuationEnabled: Bool {
        get { defaults?.object(forKey: smartPunctuationKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: smartPunctuationKey) }
    }
    private static let smartPunctuationKey = "key_smart_punctuation"

    /// iOS's Auto-Capitalization: shift turns itself on at the start of a
    /// sentence on the English layout (default on, as on iOS).
    static var autoCapitalizationEnabled: Bool {
        get { defaults?.object(forKey: autoCapitalizationKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: autoCapitalizationKey) }
    }
    private static let autoCapitalizationKey = "key_auto_capitalization"

    /// Swipe typing: drag across the keys to type a whole word (default off).
    /// Off by default because promotion changes what every drag on the
    /// keyboard does, and it should not alter ordinary typing until its
    /// decode accuracy has been measured.
    static var swipeEnabled: Bool {
        get { defaults?.object(forKey: swipeKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: swipeKey) }
    }
    private static let swipeKey = "key_swipe_mode"

    /// Swipe typing's trail in changing colours instead of one blue.
    static var colourfulSwipeTrail: Bool {
        get { defaults?.bool(forKey: colourfulSwipeTrailKey) ?? false }
        set { defaults?.set(newValue, forKey: colourfulSwipeTrailKey) }
    }
    private static let colourfulSwipeTrailKey = "key_colourful_swipe_trail"

    /// A space after each swiped Latin word (default on); off, the word is left unspaced.
    static var swipeAutospace: Bool {
        get { defaults?.object(forKey: swipeAutospaceKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: swipeAutospaceKey) }
    }
    private static let swipeAutospaceKey = "key_swipe_autospace"

    /// Backspace swipe removes a word per step instead of a character.
    static var dragDeleteByWord: Bool {
        get { defaults?.bool(forKey: dragDeleteByWordKey) ?? false }
        set { defaults?.set(newValue, forKey: dragDeleteByWordKey) }
    }
    private static let dragDeleteByWordKey = "key_drag_delete_by_word"

    /// Rolling log of gestures that moved or became something other than a
    /// plain tap, so mis-swipes can be diagnosed from a real device. Written
    /// by the extension, copied out from Settings. Holds the key label.
    static var gestureLog: [String] {
        get { defaults?.synchronize(); return defaults?.stringArray(forKey: gestureLogKey) ?? [] }
        set { defaults?.set(newValue, forKey: gestureLogKey); defaults?.synchronize() }
    }
    private static let gestureLogKey = "key_gesture_log"

    static func logGesture(_ line: String) {
        gestureLog = Array((gestureLog + [line]).suffix(200))
    }

    /// "Record corrections": the keyboard logs what you do with its
    /// corrections (TypingLog), to improve the model. Off by default; it
    /// needs Full Access to write the log.
    static var typingLogEnabled: Bool {
        get { defaults?.synchronize(); return defaults?.bool(forKey: typingLogKey) ?? false }
        set { defaults?.set(newValue, forKey: typingLogKey); defaults?.synchronize() }
    }
    private static let typingLogKey = "key_typing_log"

    /// The log, in the App Group container the app exports it from.
    static var typingLogURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("typing-log.jsonl")
    }

    /// "Record two-finger swipes": the keyboard logs how each multi-finger swipe
    /// looked and was decoded (SwipeLog), for tuning. Off by default; it needs
    /// Full Access to write the log.
    static var swipeLogEnabled: Bool {
        get { defaults?.synchronize(); return defaults?.bool(forKey: swipeLogKey) ?? false }
        set { defaults?.set(newValue, forKey: swipeLogKey); defaults?.synchronize() }
    }
    private static let swipeLogKey = "key_swipe_log"

    /// "Swipe engine": the Current decoder, or the Nintype-style one that reads every touch (NintypeDecoder).
    /// Read per swipe, so a change applies at once.
    static var swipeEngine: SwipeEngineChoice {
        get { defaults?.synchronize(); return defaults?.string(forKey: swipeEngineKey).flatMap(SwipeEngineChoice.init) ?? .current }
        set { defaults?.set(newValue.rawValue, forKey: swipeEngineKey); defaults?.synchronize() }
    }
    private static let swipeEngineKey = "key_swipe_engine"

    /// "Nintype touches" (with the Nintype-style engine): letters type on lift, and a touch that is not a
    /// simple tap (NintypeDecoder.isSimpleTap) is a stroke for the decoder. Off by default.
    static var nintypeTouches: Bool {
        get { defaults?.bool(forKey: nintypeTouchesKey) ?? false }
        set { defaults?.set(newValue, forKey: nintypeTouchesKey); defaults?.synchronize() }
    }
    private static let nintypeTouchesKey = "key_nintype_touches"

    static var swipeLogURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("swipe-log.jsonl")
    }

    /// "Record timing": the keyboard appends how long its lookups take
    /// (TimingLog) to a file the app exports. Off by default.
    static var timingLogEnabled: Bool {
        get { defaults?.synchronize(); return defaults?.bool(forKey: timingLogKey) ?? false }
        set { defaults?.set(newValue, forKey: timingLogKey); defaults?.synchronize() }
    }
    private static let timingLogKey = "key_timing_log"

    static var timingLogURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("timing-log.txt")
    }

    /// The keyboard's learned data (word counts, kept words, learned and
    /// rejected corrections, touch model) lives in its own container, which
    /// the app can't reach. The keyboard copies it here each time it goes
    /// away (needs Full Access) for the app's backup, and loads it back from
    /// here when it sees a new `keyboardRestoreCount`.
    static var keyboardDataURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("keyboard-data", isDirectory: true)
    }

    /// The App Group the keyboard last opened with, written each time it
    /// appears, so the app can show whether the two share one (a sideloaded
    /// build may not). Needs Full Access to write.
    static var keyboardAppGroup: String? {
        get { defaults?.synchronize(); return defaults?.string(forKey: keyboardAppGroupKey) }
        set { defaults?.set(newValue, forKey: keyboardAppGroupKey); defaults?.synchronize() }
    }
    private static let keyboardAppGroupKey = "key_keyboard_app_group"

    /// Bumped by the app's "Restore from backup".
    static var keyboardRestoreCount: Int {
        get { defaults?.synchronize(); return defaults?.integer(forKey: keyboardRestoreKey) ?? 0 }
        set { defaults?.set(newValue, forKey: keyboardRestoreKey); defaults?.synchronize() }
    }
    private static let keyboardRestoreKey = "key_keyboard_restore"

    /// Counters the keyboard compares with its own copy: they belong to this
    /// install, so a backup leaves them out and a restore keeps them (a
    /// restored reset counter would make the keyboard forget everything).
    static let installOnlyKeys = [learnedWordsResetKey, learnedWordRemovalsKey, learnedCorrectionRemovalsKey, keyboardRestoreKey,
                                  keyboardAppGroupKey]

    /// Clipboard history: the keyboard keeps what you copy and paste and
    /// lists it, with your pinned snippets, behind a button in the
    /// quick-settings strip (default off: it needs Full Access and keeps what
    /// you copy).
    static var clipboardHistoryEnabled: Bool {
        get { defaults?.synchronize(); return defaults?.object(forKey: clipboardHistoryKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: clipboardHistoryKey); defaults?.synchronize() }
    }
    private static let clipboardHistoryKey = "key_clipboard_history"

    /// Khmer dictation: the keyboard's mic, and the app keeping the voice model loaded. On by default.
    /// Opt-in audio/context suggestions in keyboard review. No automatic replacements.
    /// Review dictated text for possible typos before inserting it; off, it goes straight in.
    static var dictationTypoCorrection: Bool {
        get { defaults?.synchronize(); return defaults?.bool(forKey: "dictationTypoCorrection") ?? false }
        set { defaults?.set(newValue, forKey: "dictationTypoCorrection"); defaults?.synchronize() }
    }
    /// What dictation listens for: "km" (the Khmer model), "en" or "fr" (one multilingual Whisper). Not mixed.
    static var dictationLanguage: String {
        get { defaults?.synchronize(); return defaults?.string(forKey: "dictationLanguage") ?? "km" }
        set { defaults?.set(newValue, forKey: "dictationLanguage"); defaults?.synchronize() }
    }
    /// The languages whose model is on the phone (the app writes it): the keyboard's button offers these.
    static var dictationLanguages: [String] {
        get { defaults?.synchronize(); return defaults?.stringArray(forKey: "dictationLanguages") ?? [] }
        set { defaults?.set(newValue, forKey: "dictationLanguages"); defaults?.synchronize() }
    }
    /// The typo review reads Khmer: English and French go straight in.
    static var dictationReviews: Bool { dictationTypoCorrection && dictationLanguage == "km" }
    static var experimentalDictationSuggestions: Bool {
        get { defaults?.synchronize(); return defaults?.bool(forKey: "experimentalDictationSuggestions") ?? false }
        set { defaults?.set(newValue, forKey: "experimentalDictationSuggestions"); defaults?.synchronize() }
    }

    static var dictationEnabled: Bool {
        get { defaults?.synchronize(); return defaults?.object(forKey: dictationKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: dictationKey); defaults?.synchronize() }
    }
    static let dictationKey = "key_dictation"

    /// Pinned snippets, then recent copies, newest first (ClipboardHistory).
    static var clipboardItems: [ClipboardItem] {
        get {
            defaults?.synchronize()
            guard let data = defaults?.data(forKey: clipboardItemsKey) else { return [] }
            return (try? JSONDecoder().decode([ClipboardItem].self, from: data)) ?? []
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults?.set(data, forKey: clipboardItemsKey)
            defaults?.synchronize()
        }
    }
    static let clipboardItemsKey = "key_clipboard_items"

    /// Learn from typing: Khmer words the user types or picks rank higher in
    /// suggestions next time, and picking a Khmer suggestion for a roman
    /// spelling the dictionary doesn't know saves it as a custom mapping
    /// (default on). Stays on the device.
    static var wordLearningEnabled: Bool {
        get { merged(wordLearningKey, legacy: legacyRomanLearningKey) }
        set { setMerged(newValue, wordLearningKey, legacy: legacyRomanLearningKey) }
    }
    private static let wordLearningKey = "key_word_learning"
    /// Learning roman spellings once had its own toggle.
    private static let legacyRomanLearningKey = "key_rm_learning_mode"

    /// A default-on setting that absorbed an older toggle: off if the user
    /// turned off either, so merging never re-enables something they disabled.
    private static func merged(_ key: String, legacy: String) -> Bool {
        (defaults?.object(forKey: key) as? Bool ?? true)
            && (defaults?.object(forKey: legacy) as? Bool ?? true)
    }

    /// Saving the merged setting retires the older toggle's value.
    private static func setMerged(_ value: Bool, _ key: String, legacy: String) {
        defaults?.set(value, forKey: key)
        defaults?.removeObject(forKey: legacy)
    }

    /// Bumped by the container app's "Forget learned words". The keyboard
    /// keeps its learned words in its own container, which the app can't
    /// reach, so it clears them when it sees a new value.
    static var learnedWordsResetCount: Int {
        get { defaults?.integer(forKey: learnedWordsResetKey) ?? 0 }
        set { defaults?.set(newValue, forKey: learnedWordsResetKey) }
    }
    private static let learnedWordsResetKey = "key_learned_words_reset"

    /// Learned words (word → times used) the keyboard mirrors here every time
    /// it saves, so the container app can list them: the store itself lives in
    /// the keyboard's own container, which the app can't reach.
    static var learnedWords: [String: Int] {
        get {
            defaults?.synchronize()
            guard let data = defaults?.data(forKey: learnedWordsKey) else { return [:] }
            return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults?.set(data, forKey: learnedWordsKey)
        }
    }
    private static let learnedWordsKey = "key_learned_words"

    /// Words removed one by one in the container app. The keyboard forgets
    /// them the next time it opens and clears the list.
    static var learnedWordRemovals: [String] {
        get { defaults?.stringArray(forKey: learnedWordRemovalsKey) ?? [] }
        set { defaults?.set(newValue, forKey: learnedWordRemovalsKey) }
    }
    private static let learnedWordRemovalsKey = "key_learned_word_removals"

    /// Corrections the user's picks taught (typed word → word picked), which
    /// the keyboard mirrors here for the container app's list.
    static var learnedCorrections: [String: String] {
        get { defaults?.synchronize(); return defaults?.dictionary(forKey: learnedCorrectionsKey) as? [String: String] ?? [:] }
        set { defaults?.set(newValue, forKey: learnedCorrectionsKey) }
    }
    private static let learnedCorrectionsKey = "key_learned_corrections"

    /// The typed words of corrections removed in the container app, forgotten
    /// as `learnedWordRemovals` are.
    static var learnedCorrectionRemovals: [String] {
        get { defaults?.stringArray(forKey: learnedCorrectionRemovalsKey) ?? [] }
        set { defaults?.set(newValue, forKey: learnedCorrectionRemovalsKey) }
    }
    private static let learnedCorrectionRemovalsKey = "key_learned_correction_removals"

    /// User-defined romanisation → Khmer pairs, oldest first.
    static var customMappings: [CustomMapping] {
        get {
            guard let data = defaults?.data(forKey: customMappingsKey),
                  let mappings = try? JSONDecoder().decode([CustomMapping].self, from: data) else {
                return []
            }
            return mappings
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults?.set(data, forKey: customMappingsKey)
            defaults?.set(customMappingsVersion + 1, forKey: customMappingsVersionKey)
        }
    }

    /// Monotonic counter bumped on every mappings edit; the keyboard compares
    /// it against the version its correction trees were built with, and
    /// rebuilds when the user changed the dictionary in the container app.
    static var customMappingsVersion: Int {
        defaults?.integer(forKey: customMappingsVersionKey) ?? 0
    }

    /// Khmer typeface for key caps and suggestions (default: system).
    static var keyboardFontRaw: String {
        get {
            // The container app and extension have independent UserDefaults
            // caches despite sharing an App Group. Refresh before reading so
            // the extension receives the latest font selection.
            defaults?.synchronize()
            return defaults?.string(forKey: keyboardFontKey) ?? "system"
        }
        set {
            defaults?.set(newValue, forKey: keyboardFontKey)
            defaults?.synchronize()
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                 CFNotificationName(keyboardFontChanged), nil, nil, true)
        }
    }
    private static let keyboardFontKey = "key_keyboard_font"
    /// Posted across processes when the font changes, so a keyboard the host
    /// keeps on screen picks it up without reading the setting per keystroke.
    static let keyboardFontChanged = "com.forcefidele.akkhara-keyboard.font-changed" as CFString

    /// The layout (Khmer or English) the keyboard last showed, restored the
    /// next time it opens.
    static var keyboardLanguageRaw: String {
        get { defaults?.string(forKey: keyboardLanguageKey) ?? "khmer" }
        set { defaults?.set(newValue, forKey: keyboardLanguageKey) }
    }
    private static let keyboardLanguageKey = "key_keyboard_language"

    /// The app UI language ("en" / "km"), shared so the keyboard's own
    /// labels follow it (iOS has no Khmer system language to follow).
    static var appLanguage: String {
        defaults?.string(forKey: "appLanguage") ?? "km"
    }

    /// `key` translated into `appLanguage` from this target's string catalog.
    static func localized(_ key: String) -> String {
        let bundle = Bundle.main.path(forResource: appLanguage, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
    /// Layouts the user made or imported, in the order they were added.
    static var customLayouts: [KhmerLayout] {
        get {
            guard let data = defaults?.data(forKey: customLayoutsKey),
                  let layouts = try? JSONDecoder().decode([KhmerLayout].self, from: data) else {
                return []
            }
            return layouts
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults?.set(data, forKey: customLayoutsKey)
            defaults?.synchronize()
        }
    }
    private static let customLayoutsKey = "key_custom_layouts"

    /// Name of the Khmer layout in use (default: NiDA).
    static var selectedLayoutName: String {
        get {
            defaults?.synchronize()
            return defaults?.string(forKey: selectedLayoutKey) ?? KhmerLayout.default.name
        }
        set {
            defaults?.set(newValue, forKey: selectedLayoutKey)
            defaults?.synchronize()
        }
    }
    private static let selectedLayoutKey = "key_khmer_layout"

    /// The Latin keyboard's letter layout (default: QWERTY).
    static var latinLayout: LatinLayout {
        get {
            defaults?.synchronize()
            return LatinLayout(rawValue: defaults?.string(forKey: latinLayoutKey) ?? "") ?? .qwerty
        }
        set {
            defaults?.set(newValue.rawValue, forKey: latinLayoutKey)
            defaults?.synchronize()
        }
    }
    private static let latinLayoutKey = "key_latin_layout"

    /// The selected layout, falling back to the default if it was deleted.
    static var selectedLayout: KhmerLayout {
        let name = selectedLayoutName
        return (KhmerLayout.builtIns + customLayouts).first { $0.name == name } ?? .default
    }
}
