//
//  SwipeEngine.swift
//  AkkharaKeyboardExtension
//
//  Feeds the bundled dictionary's unigrams, the user's learned words and the
//  custom dictionary into a SwipeLexicon per language.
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
    /// SharedStore.customMappingsVersion the lexicons hold.
    private var mappingsVersion = -1
    /// What one learned use counts as: the 1000th commonest word's count.
    private var khmerUnit = 1, latinUnit = 1
    private var building = false
    /// NintypeDecoder's tries (see NinTrieCache): built on first use, rebuilt behind a learned word, dropped with the lexicon.
    private let trieCache = NinTrieCache()
    /// Bumped by `invalidate()`, so a build started for the old layout does
    /// not publish over the new one.
    private var generation = 0

    private init() {}

    /// Lexicon for a language, or nil while the build is still running.
    func lexicon(for language: KeyboardLanguage) -> SwipeLexicon? {
        lock.lock(); defer { lock.unlock() }
        return language == .khmer ? khmer : latin
    }

    /// The Nintype-style engine's trie for a language, or nil while the lexicon is still building.
    /// Built on the calling (suggestion) queue the first time.
    func trie(for language: KeyboardLanguage) -> NinTrie? {
        let isKhmer = language == .khmer
        return trieCache.trie(isKhmer: isKhmer) { [self] in
            lock.lock(); defer { lock.unlock() }
            return (isKhmer ? khmer : latin)?.entries
        }
    }

    /// The Nintype-style engine is off: give its memory back.
    func dropTries() { trieCache.removeAll() }

    /// Build both lexicons off the main thread. Safe to call repeatedly: a
    /// no-op unless they're missing or the Latin languages changed.
    func buildIfNeeded() {
        let languages = SharedStore.latinLanguages
        let version = SharedStore.customMappingsVersion
        lock.lock()
        if !building, khmer != nil, latinLanguages != languages || mappingsVersion != version {
            // Rebuilt whole: swipe is opt-in and the language list rarely changes.
            khmer = nil
            latin = nil
            trieCache.reset()
            generation += 1
        }
        guard !building, khmer == nil else { lock.unlock(); return }
        building = true
        latinLanguages = languages
        mappingsVersion = version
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

            let corrector = AkkharaCorrector.shared
            var khmerCounts: [String: Int] = [:]
            var khmerRanked = 0, khmerUnit = 1
            dictionary.forEachUnigram(lang: AkkharaDictionary.langKhmer) { word, _, count in
                khmerCounts[word] = count
                khmerRanked += 1
                if khmerRanked == 1000 { khmerUnit = max(count, 1) }
            }
            // Learned words count a top-1000 word's weight per use, so a word the
            // user typed is swipeable and outranks rarer look-alikes.
            for (word, uses) in corrector.personal.wordCounts() { khmerCounts[word, default: 0] += uses * khmerUnit }
            for mapping in SharedStore.customMappings {
                let word = mapping.khmer.replacingOccurrences(of: "\u{200B}", with: "")
                khmerCounts[word, default: 0] += khmerUnit
            }
            var khmerLexicon = SwipeLexicon(grid: khmerGrid)
            for (word, count) in khmerCounts { khmerLexicon.insert(word: word, count: count) }

            // Accented letters are the popup alternates of their base keys,
            // so était swipes as e-t-a-i-t. A word two languages share is kept
            // once, at its higher count: French's 18 "morning" must not stand
            // for English's 1512, or "mourning" (the same path) outranks it.
            var latinLexicon = SwipeLexicon(grid: latinGrid)
            var counts: [String: Int] = [:]
            var latinUnit = 1
            for language in languages {
                var ranked = 0
                dictionary.forEachUnigram(lang: language.dbLang) { word, _, count in
                    counts[word] = max(counts[word] ?? 0, count)
                    ranked += 1
                    if ranked == 1000 { latinUnit = max(latinUnit, count) }
                }
            }
            for language in languages {
                for (word, uses) in corrector.latinPersonal[language]?.wordCounts() ?? [:] {
                    counts[word, default: 0] += uses * latinUnit
                }
            }
            for (word, count) in counts { latinLexicon.insert(word: word, count: count) }

            self.lock.lock()
            if generation == self.generation {
                self.khmer = khmerLexicon
                self.latin = latinLexicon
                self.trieCache.reset()
                self.khmerUnit = khmerUnit
                self.latinUnit = latinUnit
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
        trieCache.reset()
        building = false
        generation += 1
        lock.unlock()
    }

    /// A word the user just learned: swipeable from now on, not from the next build.
    func learned(_ word: String, khmer isKhmer: Bool) {
        lock.lock(); defer { lock.unlock() }
        // In place, so the lexicon's storage is not copied.
        let entries: () -> [SwipeLexicon.Entry]? = { [self] in
            lock.lock(); defer { lock.unlock() }
            return (isKhmer ? khmer : latin)?.entries
        }
        if isKhmer {
            if khmer?.contains(word) == false { khmer?.insert(word: word, count: khmerUnit); trieCache.refresh(isKhmer: true, entries: entries) }
        } else if latin?.contains(word) == false {
            latin?.insert(word: word, count: latinUnit)
            trieCache.refresh(isKhmer: false, entries: entries)
        }
    }

    /// Learned words were forgotten or restored: rebuild from the stores.
    func rebuild() {
        lock.lock()
        let inUse = khmer != nil || building
        lock.unlock()
        invalidate()
        if inUse { buildIfNeeded() }
    }
}
