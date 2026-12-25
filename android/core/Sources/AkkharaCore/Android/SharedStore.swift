//
//  SharedStore.swift
//  AkkharaCore (Android)
//
//  The iOS SharedStore's API over the settings the Kotlin side pushes
//  (Engine "configure"). iOS shares them through an App Group because the
//  keyboard and the app are separate processes; on Android they are one app,
//  so what iOS mirrors to the app (learned words, restores) has nowhere to go.
//

import Foundation

struct CustomMapping: Codable, Equatable, Identifiable {
    let khmer: String
    let roman: String

    var id: String { khmer + "|" + roman }
}

enum SharedStore {
    /// What the user chose in the app, as the Kotlin side sends it.
    struct Settings: Codable, Equatable {
        var latinLanguages = ["en"]
        var autoCorrection = true
        var wordLearning = true
        var romanCorrection = false
        var khmerRepeat = true
        var layout = KhmerLayout.default.name
        var latinLayout = LatinLayout.qwerty.rawValue
        var realWordModel = RealWordModel.neural.rawValue
        var experimentalDictationSuggestions: Bool?
        var customMappings: [CustomMapping] = []
        /// The user's own Khmer layouts, chosen by name like the built-in ones.
        var customLayouts: [KhmerLayout] = []
    }

    // ponytail: read off the engine thread by the tree builds unlocked; a
    // settings change mid-build at worst rebuilds once more.
    static var experimentalDictationSuggestions: Bool { settings.experimentalDictationSuggestions == true }

    static var settings = Settings() {
        didSet {
            if settings.customMappings != oldValue.customMappings { customMappingsVersion += 1 }
        }
    }

    static var latinLanguages: [LatinLanguage] {
        settings.latinLanguages.compactMap(LatinLanguage.init(rawValue:))
    }
    static var autoCorrectionEnabled: Bool { settings.autoCorrection }
    static var wordLearningEnabled: Bool { settings.wordLearning }
    static var romanCorrectionEnabled: Bool { settings.romanCorrection }
    static var khmerRepeatEnabled: Bool { settings.khmerRepeat }
    static var selectedLayout: KhmerLayout {
        (KhmerLayout.builtIns + settings.customLayouts).first { $0.name == settings.layout } ?? .default
    }
    static var customMappings: [CustomMapping] {
        get { settings.customMappings }
        set { settings.customMappings = newValue }
    }
    private(set) static var customMappingsVersion = 0
    /// What judges a correctly spelled word against its sentence; the neural model by default, as on iOS.
    static var realWordModel: RealWordModel { RealWordModel(rawValue: settings.realWordModel) ?? .neural }

    // The app reads the engine directly: nothing to mirror or restore.
    static let appGroupID: String? = nil
    static let keyboardDataURL: URL? = nil
    static let keyboardRestoreCount = 0
    /// "Forget learned words" bumps it; the corrector forgets when it differs from the count it last applied.
    static var learnedWordsResetCount: Int {
        get { UserDefaults.standard.integer(forKey: "learnedWordsResetRequested") }
        set { UserDefaults.standard.set(newValue, forKey: "learnedWordsResetRequested") }
    }
    static var learnedWords: [String: Int] = [:]
    static var learnedWordRemovals: [String] = []
    static var learnedCorrections: [String: String] = [:]
    static var learnedCorrectionRemovals: [String] = []
}
