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
    /// Every enabled Latin language's words on the one Latin layout.
    private var latin: SwipeLexicon?
    /// The Latin languages `latin` holds (or is being built with).
    private var latinLanguages: [LatinLanguage] = []
    private var building = false
    /// Bumped by `invalidate()`, so a build started for the old layout does
    /// not publish over the new one.
    private var generation = 0

    private init() {}

    /// Lexicon for a language, or nil while the build is still running.
    func lexicon(for language: KeyboardLanguage) -> SwipeLexicon? {
        lock.lock(); defer { lock.unlock() }
        return language == .khmer ? khmer : latin
    }

    /// Build both lexicons off the main thread. Safe to call repeatedly: a
    /// no-op unless they're missing or the Latin languages changed.
    func buildIfNeeded() {
        let languages = SharedStore.latinLanguages
        lock.lock()
        if !building, khmer != nil, latinLanguages != languages {
            // Rebuilt whole: swipe is opt-in and the language list rarely changes.
            khmer = nil
            latin = nil
            generation += 1
        }
        guard !building, khmer == nil else { lock.unlock(); return }
        building = true
        latinLanguages = languages
        let generation = self.generation
        lock.unlock()

        guard let dictionary = AkkharaCorrector.shared.dictionary else {
            // Not stuck "building" forever: the next call tries again.
            lock.lock(); building = false; lock.unlock()
            return
        }
        // Read on the caller's (main) thread, where the layouts are set.
        let khmerGrid = KeyboardLayouts.grid(language: .khmer, page: .normal)
        let latinGrid = KeyboardLayouts.grid(language: .english, page: .normal)

        // .utility, matching the suggestion queue: the extension's CPU budget
        // is small and index building must never starve touch handling.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }

            var khmerLexicon = SwipeLexicon(grid: khmerGrid)
            dictionary.forEachUnigram(lang: AkkharaDictionary.langKhmer) { word, _, count in
                khmerLexicon.insert(word: word, count: count)
            }

            // Accented letters are the popup alternates of their base keys,
            // so était swipes as e-t-a-i-t. A word two languages share is kept
            // once, at its higher count: French's 18 "morning" must not stand
            // for English's 1512, or "mourning" (the same path) outranks it.
            var latinLexicon = SwipeLexicon(grid: latinGrid)
            var counts: [String: Int] = [:]
            for language in languages {
                dictionary.forEachUnigram(lang: language.dbLang) { word, _, count in
                    counts[word] = max(counts[word] ?? 0, count)
                }
            }
            for (word, count) in counts { latinLexicon.insert(word: word, count: count) }

            self.lock.lock()
            if generation == self.generation {
                self.khmer = khmerLexicon
                self.latin = latinLexicon
                self.building = false
            }
            self.lock.unlock()
        }
    }

    /// Drop the lexicons after a layout changed; key indices are
    /// positions on the grid, so the old ones would decode nonsense.
    func invalidate() {
        lock.lock()
        khmer = nil
        latin = nil
        building = false
        generation += 1
        lock.unlock()
    }
}
