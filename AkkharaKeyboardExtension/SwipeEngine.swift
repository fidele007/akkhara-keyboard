//
//  SwipeEngine.swift
//  AkkharaKeyboardExtension
//
//  Feeds the bundled dictionary's unigrams into a SwipeLexicon per language.
//
//  Glue only: every decision worth testing lives in AkkharaKit/SwipeLexicon,
//  which this file keeps free of any SQLite dependency. Mirrors
//  AkkharaCorrector's build pattern — background thread, published under a
//  lock once complete — because the suggestion queue reads it.
//

import Foundation

final class SwipeEngine {

    static let shared = SwipeEngine()

    private let lock = NSLock()
    private var khmer: SwipeLexicon?
    private var english: SwipeLexicon?
    private var building = false

    private init() {}

    /// Lexicon for a language, or nil while the build is still running.
    func lexicon(for language: KeyboardLanguage) -> SwipeLexicon? {
        lock.lock(); defer { lock.unlock() }
        return language == .khmer ? khmer : english
    }

    /// Build both lexicons off the main thread. Safe to call repeatedly; the
    /// second call is a no-op.
    func buildIfNeeded() {
        lock.lock()
        guard !building, khmer == nil else { lock.unlock(); return }
        building = true
        lock.unlock()

        guard let dictionary = AkkharaCorrector.shared.dictionary else { return }

        // .utility, matching the suggestion queue: the extension's CPU budget
        // is small and index building must never starve touch handling.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }

            var khmerLexicon = SwipeLexicon(grid: KeyboardLayouts.grid(language: .khmer, page: .normal))
            dictionary.forEachUnigram(lang: AkkharaDictionary.langKhmer) { word, _, count in
                khmerLexicon.insert(word: word, count: count)
            }

            var englishLexicon = SwipeLexicon(grid: KeyboardLayouts.grid(language: .english, page: .normal))
            dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, count in
                englishLexicon.insert(word: word, count: count)
            }

            self.lock.lock()
            self.khmer = khmerLexicon
            self.english = englishLexicon
            self.building = false
            self.lock.unlock()
        }
    }
}
