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
    /// (must match the App Groups capability on BOTH targets).
    static let appGroupID = "group.com.forcefidele.akkhara-keyboard"

    static let defaults = UserDefaults(suiteName: appGroupID)

    // Preference keys (named after the Android KeyboardPreferences equivalents).
    private static let romanCorrectionKey = "key_rm_correction_mode"
    private static let englishCorrectionKey = "key_en_correction_mode"
    private static let customMappingsKey = "key_custom_mappings"
    private static let customMappingsVersionKey = "key_custom_mappings_version"

    /// Roman → Khmer suggestions for Latin input (default on).
    static var romanCorrectionEnabled: Bool {
        get { defaults?.object(forKey: romanCorrectionKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: romanCorrectionKey) }
    }

    /// English corrections/completions for Latin input (default on).
    static var englishCorrectionEnabled: Bool {
        get { defaults?.object(forKey: englishCorrectionKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: englishCorrectionKey) }
    }

    /// Pinyin-style commit: pressing space while typing a roman word replaces
    /// it with the top Khmer candidate instead of inserting a space
    /// (default off — it hijacks space for ordinary English typing).
    static var romanAutoCommitEnabled: Bool {
        get { defaults?.object(forKey: romanAutoCommitKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: romanAutoCommitKey) }
    }
    private static let romanAutoCommitKey = "key_rm_auto_commit_mode"

    /// Learn from picks: choosing a Khmer suggestion for a roman spelling the
    /// dictionary doesn't know saves it as a custom mapping (default on).
    static var romanLearningEnabled: Bool {
        get { defaults?.object(forKey: romanLearningKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: romanLearningKey) }
    }
    private static let romanLearningKey = "key_rm_learning_mode"

    /// iOS-style auto-correction on the English layout: space or punctuation
    /// replaces a misspelled word with the highlighted correction (default on,
    /// as on iOS).
    static var autoCorrectionEnabled: Bool {
        get { defaults?.object(forKey: autoCorrectionKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: autoCorrectionKey) }
    }
    private static let autoCorrectionKey = "key_auto_correction"

    /// Auto-correction of Khmer text: space or ។ replaces a Khmer word the
    /// dictionary can't read with the one clear correction one typo away
    /// (KhmerAutocorrect; default on).
    static var khmerAutoCorrectionEnabled: Bool {
        get { defaults?.object(forKey: khmerAutoCorrectionKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: khmerAutoCorrectionKey) }
    }
    private static let khmerAutoCorrectionKey = "key_khmer_auto_correction"

    /// iOS's "." shortcut: a double space on the English layout types a
    /// period and a space (default on, as on iOS).
    static var periodShortcutEnabled: Bool {
        get { defaults?.object(forKey: periodShortcutKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: periodShortcutKey) }
    }
    private static let periodShortcutKey = "key_period_shortcut"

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

    /// iOS's Enable Caps Lock: double-tapping shift locks it on (default on).
    static var capsLockEnabled: Bool {
        get { defaults?.object(forKey: capsLockKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: capsLockKey) }
    }
    private static let capsLockKey = "key_caps_lock"

    /// Swipe typing: drag across the keys to type a whole word (default off).
    /// Off by default because promotion changes what every drag on the
    /// keyboard does, and it should not alter ordinary typing until its
    /// decode accuracy has been measured.
    static var swipeEnabled: Bool {
        get { defaults?.object(forKey: swipeKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: swipeKey) }
    }
    private static let swipeKey = "key_swipe_mode"

    /// Flicking a Khmer consonant down types its subscript (្ + consonant) in
    /// one gesture; flicking up still types the SHIFT character (default on).
    static var subscriptFlickEnabled: Bool {
        get { defaults?.object(forKey: subscriptFlickKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: subscriptFlickKey) }
    }
    private static let subscriptFlickKey = "key_subscript_flick"

    /// Learn from typing: Khmer words the user types or picks rank higher in
    /// suggestions next time (default on). Stays on the device.
    static var wordLearningEnabled: Bool {
        get { defaults?.object(forKey: wordLearningKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: wordLearningKey) }
    }
    private static let wordLearningKey = "key_word_learning"

    /// Bumped by the container app's "Forget learned words". The keyboard
    /// keeps its learned words in its own container, which the app can't
    /// reach, so it clears them when it sees a new value.
    static var learnedWordsResetCount: Int {
        get { defaults?.integer(forKey: learnedWordsResetKey) ?? 0 }
        set { defaults?.set(newValue, forKey: learnedWordsResetKey) }
    }
    private static let learnedWordsResetKey = "key_learned_words_reset"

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
        }
    }
    private static let keyboardFontKey = "key_keyboard_font"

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

    /// The selected layout, falling back to the default if it was deleted.
    static var selectedLayout: KhmerLayout {
        let name = selectedLayoutName
        return (KhmerLayout.builtIns + customLayouts).first { $0.name == name } ?? .default
    }
}
