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
    /// Bumped by `invalidate()`, so a build started for the old layout does
    /// not publish over the new one.
    private var generation = 0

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
        let generation = self.generation
        lock.unlock()

        guard let dictionary = AkkharaCorrector.shared.dictionary else { return }
        // Read on the caller's (main) thread, where the layout is set.
        let khmerGrid = KeyboardLayouts.grid(language: .khmer, page: .normal)

        // .utility, matching the suggestion queue: the extension's CPU budget
        // is small and index building must never starve touch handling.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }

            var khmerLexicon = SwipeLexicon(grid: khmerGrid)
            dictionary.forEachUnigram(lang: AkkharaDictionary.langKhmer) { word, _, count in
                khmerLexicon.insert(word: word, count: count)
            }

            var englishLexicon = SwipeLexicon(grid: KeyboardLayouts.grid(language: .english, page: .normal))
            dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, count in
                englishLexicon.insert(word: word, count: count)
            }

            self.lock.lock()
            if generation == self.generation {
                self.khmer = khmerLexicon
                self.english = englishLexicon
                self.building = false
            }
            self.lock.unlock()
        }
    }

    /// Drop the lexicons after the Khmer layout changed; key indices are
    /// positions on the grid, so the old ones would decode nonsense.
    func invalidate() {
        lock.lock()
        khmer = nil
        english = nil
        building = false
        generation += 1
        lock.unlock()
    }
}
