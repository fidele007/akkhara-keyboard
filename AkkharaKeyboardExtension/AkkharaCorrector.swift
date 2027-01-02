//
//  AkkharaCorrector.swift
//  AkkharaKeyboardExtension
//
//  Fuzzy spelling correction, ported from the Android SpellCorrector. Builds
//  per-language BK-trees from the bundled unigram list (once, in the background)
//  and, for a possibly-misspelled word, returns dictionary words within a
//  length-based edit-distance tolerance, re-ranked by bi-/tri-gram context.
//
//  Roman→Khmer suggestions come from RomanRanker: exact, fuzzy (the roman
//  BK-tree, Android's bkRM, built from the unigram `other` column) and prefix
//  matches over every romanisation in the dictionary, plus the likely
//  unstored spellings in RomanSpellings.tsv, ranked by n-gram context.
//  Until the trees are ready, `correct` falls back to an exact
//  roman-prefix lookup so the bar is never silently empty.
//

#if canImport(UIKit)
import UIKit
#else
import Foundation
#endif
#if canImport(os)
import os
#endif

final class AkkharaCorrector {

    /// Shared instance so the BK-trees are built once per extension process,
    /// not once per keyboard presentation.
    static let shared = AkkharaCorrector()

    let dictionary = AkkharaDictionary()

    /// The user's learned Khmer counts, blended into every dictionary query.
    /// Kept in the extension's own container: without Full Access the
    /// keyboard can't count on writing to the App Group.
    let personal: PersonalNgrams
    /// The user's learned counts per Latin language, saved beside Khmer's.
    let latinPersonal: [LatinLanguage: PersonalNgrams]
    /// Words no dictionary knows, seen once this session: learned from
    /// their second use, so a one-off slip the keyboard couldn't correct
    /// isn't accepted as a word from then on. Main thread only.
    /// ponytail: in memory, so a word used once per session is never
    /// learned; persist it if that turns out to matter.
    private var seenOnce: Set<String> = []
    private var unsavedLearns = 0
    /// Words the user kept over an auto-correction, by lowercased form.
    /// Guarded by `keptLock`: kept on the main thread, read from the
    /// suggestion queue.
    private var keptWords: [String: String]
    /// The word the user picked from the bar for a misspelling, by the
    /// misspelling lowercased (tesy → test). Guarded by `keptLock` too.
    private var learnedCorrections: [String: String]
    /// The last learned correction applied: the text before it, the typed
    /// word and what it became (retypes). Guarded by `keptLock` too.
    private var lastLearnedFix: (head: String, typed: String, correction: String)?
    /// Khmer words the user picked for roman spellings no stored spelling
    /// gives them, with how often: roman → word → picks (mor → មក). Ranked
    /// like the dictionary's spellings, not forced. Guarded by `keptLock` too.
    private var learnedSpellings: [String: [String: Int]]
    /// Auto-corrections the user undid, by the typed word lowercased: the
    /// corrections (lowercased) never to make of it again (ot → it undone
    /// leaves ot → to). The typed word itself is only kept once the user
    /// goes on with it unchanged. Guarded by `keptLock` too.
    private var rejectedCorrections: [String: Set<String>]
    /// Where this user's taps land on each letter key, Latin or Khmer (TouchModel),
    /// saved in the keyboard's own defaults. Main thread only.
    private(set) var touchModel = UserDefaults.standard.data(forKey: AkkharaCorrector.touchModelKey)
        .flatMap { try? JSONDecoder().decode(TouchModel.self, from: $0) } ?? TouchModel()
    private static let touchModelKey = "touchModel"
    /// Words kept once (TypingRules.keepsForGood), lowercased, saved in the
    /// keyboard's own defaults. Main thread only.
    private var keptOnce = Set(UserDefaults.standard.stringArray(forKey: keptOnceKey) ?? [])
    private static let keptOnceKey = "keptOnceWords"
    /// Real words picked over once, with the word picked, lowercased
    /// (TypingRules.learnsRealWordPick), saved in the keyboard's own
    /// defaults. Main thread only.
    private var pickedOnce = UserDefaults.standard.dictionary(forKey: pickedOnceKey) as? [String: String] ?? [:]
    private static let pickedOnceKey = "pickedOnceWords"
    /// Words kept once, left alone until the keyboard is next shown.
    /// Guarded by `keptLock`.
    private var keptForNow: Set<String> = []
    private let keptLock = NSLock()
    private let saveQueue = DispatchQueue(label: "akkhara.learned-words.save", qos: .utility)

    /// Everything a correction pass reads, bundled so it can be swapped in
    /// atomically. Immutable once built.
    private struct TreeSet {
        let khmer: BKTree
        let roman: BKTree
        let romanRanker: RomanRanker
        let segmenter: KhmerSegmenter
        /// User-defined roman→Khmer mappings, always offered first: the
        /// user wrote them, so they outrank anything the dictionary scores.
        let customRoman: [String: String]
        /// Every Khmer word, folded (KhmerAutocorrect.fold), so a correct
        /// spelling variant is never auto-corrected.
        let foldedKhmer: Set<String>
        /// How often each Khmer slip happens (KhmerSlips.tsv), on the Khmer
        /// tree's layout.
        let slips: KhmerAutocorrect.SlipModel?
        /// rankRoman's last full ranking: the bar's lookup and Space's
        /// auto-commit check rank the same word in the same sentence.
        let lastRoman = RomanRankingCache()
    }

    private final class RomanRankingCache {
        struct Key: Equatable {
            let roman: String, prevOne: String, prevTwo: String, sentence: String?
            let learned: [String], personalVersion: Int
        }
        let lock = NSLock()
        var key: Key?
        var ranked: [RomanRanker.Candidate] = []
    }

    /// Guards `treeSet`: `correct`/`segmenter` run on the keyboard's suggestion
    /// queue while finished builds are swapped in from the main thread.
    private let stateLock = NSLock()
    private var treeSet: TreeSet?
    /// A Latin language's words for fuzzy correction, and their usual
    /// capitalisation (i → I, paris → Paris).
    private struct LatinTrees {
        let tree: BKTree
        let specialCases: [String: String]
    }

    /// Trees for the enabled Latin languages, each published as soon as it is
    /// built (a fraction of the whole build), so Latin auto-correction works
    /// from the first word after a launch. Guarded by `stateLock`.
    private var latin: [LatinLanguage: LatinTrees] = [:]
    /// The languages `latin` was last built for; main thread only.
    private var builtLatinLanguages: Set<LatinLanguage> = []
    private var buildingLatin = false

    /// Splits spaceless Khmer runs into words; built with the trees, nil until then.
    var segmenter: KhmerSegmenter? {
        stateLock.lock(); defer { stateLock.unlock() }
        return treeSet?.segmenter
    }

    private var ready = false
    /// The last sentence khmerModelTokens cut: typing a word asks for the
    /// same one at each keystroke.
    private var lastTokens: (sentence: String, tokens: [String])?
    private let tokensLock = NSLock()
    private var building = false
    /// SharedStore.customMappingsVersion the current trees were built with.
    private var builtMappingsVersion = -1
    /// The Khmer layout whose neighbouring keys the Khmer tree measures typos with.
    private var builtKhmerLayout: KhmerLayout?
    private var readyObservers: [() -> Void] = []

    var isReady: Bool { ready }

    /// Rebuild the trees when the user edited the custom dictionary in the
    /// container app or picked another Khmer layout (whose neighbouring keys
    /// the Khmer tree measures typos with) since they were built, and the
    /// Latin trees when they
    /// changed the Latin languages. The old trees keep serving until the
    /// replacements are swapped in. Called whenever the keyboard appears.
    func refreshIfNeeded() {
        if !buildingLatin, builtLatinLanguages != Set(SharedStore.latinLanguages) {
            buildLatinTreesInBackground()
        }
        guard ready, !building,
              builtMappingsVersion != SharedStore.customMappingsVersion
                || builtKhmerLayout != SharedStore.selectedLayout else { return }
        buildTreesInBackground()
    }

    /// Invoke `observer` on the main thread once the BK-trees finish building
    /// (immediately if they already have). Lets the keyboard refresh the
    /// suggestion bar the moment fuzzy correction becomes available.
    func notifyWhenReady(_ observer: @escaping () -> Void) {
        if ready {
            observer()
        } else {
            readyObservers.append(observer)
        }
    }

    private init() {
        personal = Self.loadPersonal()
        latinPersonal = Dictionary(uniqueKeysWithValues: LatinLanguage.allCases.map { ($0, Self.loadPersonal($0)) })
        keptWords = Self.loadKept()
        learnedCorrections = Self.loadCorrections()
        learnedSpellings = Self.loadSpellings()
        rejectedCorrections = Self.loadRejected()
        dictionary?.personal = personal
        dictionary?.latinPersonal = Dictionary(uniqueKeysWithValues: latinPersonal.map { ($0.key.dbLang, $0.value) })
        // Latin first: auto-correction needs only it.
        buildLatinTreesInBackground()
        buildTreesInBackground()
    }

    /// Build a tree for each enabled Latin language that lacks one, publishing
    /// each as it's done, and drop the trees of languages turned off. Only
    /// the new language's tree is built, so turning French on doesn't hold
    /// two copies of everything.
    private func buildLatinTreesInBackground() {
        guard let dictionary, !buildingLatin else { return }
        buildingLatin = true
        let wanted = SharedStore.latinLanguages
        stateLock.lock()
        latin = latin.filter { wanted.contains($0.key) }
        let have = Set(latin.keys)
        stateLock.unlock()
        // Serial with the Khmer build's queue would delay it; a queue of its own.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for language in wanted where !have.contains(language) {
                let tree = BKTree()
                var special: [String: String] = [:]
                dictionary.forEachUnigram(lang: language.dbLang) { word, other, _ in
                    LatinRanker.add(word, to: tree)
                    if !other.isEmpty { special[word] = other }
                }
                guard let self else { return }
                self.stateLock.lock()
                self.latin[language] = LatinTrees(tree: tree, specialCases: special)
                self.stateLock.unlock()
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.builtLatinLanguages = Set(wanted)
                self.buildingLatin = false
                // The list changed again while this build ran.
                if Set(SharedStore.latinLanguages) != self.builtLatinLanguages {
                    self.buildLatinTreesInBackground()
                }
            }
        }
    }

    // MARK: - Learning

    private static var personalURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("learned-words.json")
    }

    /// Where `language`'s learned counts are saved (Khmer's: `personalURL`).
    private static func personalURL(_ language: LatinLanguage) -> URL? {
        personalURL?.deletingLastPathComponent().appendingPathComponent("learned-words-\(language.rawValue).json")
    }

    private static func loadPersonal(_ language: LatinLanguage? = nil) -> PersonalNgrams {
        guard let url = language.map(personalURL) ?? personalURL, let data = try? Data(contentsOf: url),
              let store = PersonalNgrams(data: data) else { return PersonalNgrams() }
        return store
    }

    /// Count one use of the Khmer `word` after `prevOne prevTwo`, unless the
    /// user turned learning off. Saved every 10 uses and when the keyboard
    /// goes away. Main thread only.
    func learnWord(_ word: String, prevOne: String, prevTwo: String) {
        guard SharedStore.wordLearningEnabled else { return }
        personal.learn(word, prevOne: prevOne, prevTwo: prevTwo)
        SwipeEngine.shared.learned(word, khmer: true)
        unsavedLearns += 1
        if unsavedLearns >= 10 { savePersonal() }
    }

    /// Write learned counts to disk if anything changed, and mirror the words
    /// into the App Group for the container app's list. Main thread only;
    /// the encoding and mirroring (tens of milliseconds for a big store)
    /// run on `saveQueue`, so the space that triggers a save doesn't lag.
    func savePersonal() {
        guard unsavedLearns > 0 else { return }
        unsavedLearns = 0
        saveQueue.async { [self] in
            let signpost = typingSignposter.beginInterval("Save learned words")
            defer { typingSignposter.endInterval("Save learned words", signpost) }
            mirrorLearnedWords()
            let files = [(Self.personalURL, personal.data())]
                + latinPersonal.map { (Self.personalURL($0.key), $0.value.data()) }
            for case let (url?, data?) in files {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Count one use of the Latin `word`, which a space or punctuation mark
    /// just finished (after any correction), after `prevOne prevTwo`, in
    /// the enabled language whose dictionary knows it best, else the
    /// sentence's. A word no dictionary knows is learned from its second
    /// use (`seenOnce`). Off when the user disabled learning. Main thread only.
    func learnLatinWord(_ word: String, prevOne: String, prevTwo: String) {
        guard SharedStore.wordLearningEnabled else { return }
        let lower = word.lowercased(), one = prevOne.lowercased(), two = prevTwo.lowercased()
        let enabled = SharedStore.latinLanguages
        guard !enabled.isEmpty else { return }
        let known = enabled.map { ($0, count(of: lower, in: $0)) }.max { $0.1 < $1.1 }
        if known?.1 == 0, !isKept(word), seenOnce.insert(lower).inserted { return }
        guard let language = known.flatMap({ $0.1 > 0 ? $0.0 : nil })
                ?? contextLanguage(prevOne: one, prevTwo: two, enabled: enabled) ?? enabled.first,
              let store = latinPersonal[language] else { return }
        store.learn(lower, prevOne: one, prevTwo: two)
        SwipeEngine.shared.learned(lower, khmer: false)
        unsavedLearns += 1
        if unsavedLearns >= 10 { savePersonal() }
    }

    /// Publish the learned words the shipped dictionary lacks (names, slang;
    /// everyday words are only counted for ranking), and the kept ones, so
    /// the container app can show and remove them.
    private func mirrorLearnedWords() {
        var words = personal.wordCounts()
        for store in latinPersonal.values {
            words.merge(store.wordCounts()) { $0 + $1 }
        }
        for word in dictionary?.shipped(Array(words.keys)) ?? [] { words[word] = nil }
        keptLock.lock()
        for word in keptWords.values where words[word] == nil { words[word] = 0 }
        let corrections = learnedCorrections
        keptLock.unlock()
        SharedStore.learnedWords = words
        mirrorCorrections(corrections)
    }

    /// Publish the learned corrections that apply, for the app's list.
    private func mirrorCorrections(_ corrections: [String: String]) {
        SharedStore.learnedCorrections = corrections.filter { appliesLearned($0.value, to: $0.key) }
    }

    /// TypingRules.appliesLearned, by the enabled languages' shipped counts.
    private func appliesLearned(_ word: String, to typed: String) -> Bool {
        let lower = typed.lowercased(), count = shippedCount(of: typed)
        // The language that knows the word best says how it's written: us is
        // English us, not French US. Until its trees are built, as picked.
        let best = SharedStore.latinLanguages.max { self.count(of: typed, in: $0) < self.count(of: typed, in: $1) }
        stateLock.lock()
        let trees = best.flatMap { latin[$0] }
        stateLock.unlock()
        return TypingRules.appliesLearned(word, to: typed, count: count, learnedCount: shippedCount(of: word),
                                          recases: trees.map { $0.specialCases[lower] == word } ?? true)
    }

    /// The most any enabled Latin language's shipped dictionary has `word`.
    private func shippedCount(of word: String) -> Int {
        SharedStore.latinLanguages.map { shippedCount(of: word, in: $0) }.max() ?? 0
    }

    func shippedCount(of word: String, in language: LatinLanguage) -> Int {
        let lower = word.lowercased()
        return dictionary?.counts(for: [lower], gram: 1, lang: language.dbLang, includingLearned: false)[lower] ?? 0
    }

    /// Whether the user's pick `learned` corrects `typed` after `prevOne
    /// prevTwo`, in a sentence of `language`: a real word is only turned into
    /// another where the sentence calls for it.
    func appliesLearned(_ learned: String, to typed: String, prevOne: String, prevTwo: String,
                        language: LatinLanguage) -> Bool {
        guard appliesLearned(learned, to: typed) else { return false }
        if learned.caseInsensitiveCompare(typed) == .orderedSame
            || shippedCount(of: typed) < LatinRanker.realWordCount { return true }
        return dictionary.map {
            LatinRanker.sentencePrefers(learned, over: typed, prevOne: prevOne, prevTwo: prevTwo,
                                        dictionary: $0, lang: language.dbLang)
        } ?? false
    }

    /// Apply what the container app asked for while the keyboard was away:
    /// "Forget learned words" (a bumped counter) and words removed one by one
    /// from its list. Then mirror what's left back to the app.
    func syncPersonalWithApp() {
        let restore = SharedStore.keyboardRestoreCount
        if UserDefaults.standard.integer(forKey: Self.restoreAppliedKey) != restore {
            UserDefaults.standard.set(restore, forKey: Self.restoreAppliedKey)
            restoreFromAppGroup()
        }
        let requested = SharedStore.learnedWordsResetCount
        let appliedKey = "learnedWordsResetCount"
        if UserDefaults.standard.integer(forKey: appliedKey) != requested {
            UserDefaults.standard.set(requested, forKey: appliedKey)
            personal.removeAll()
            latinPersonal.values.forEach { $0.removeAll() }
            SwipeEngine.shared.rebuild()
            seenOnce = []
            unsavedLearns = 1
            keptLock.lock()
            let forgotten = Array(keptWords.values)
            keptWords = [:]
            keptForNow = []
            learnedCorrections = [:]
            learnedSpellings = [:]
            rejectedCorrections = [:]
            keptLock.unlock()
            touchModel = TouchModel()
            UserDefaults.standard.removeObject(forKey: Self.touchModelKey)
            UserDefaults.standard.removeObject(forKey: Self.customPicksKey)
            UserDefaults.standard.removeObject(forKey: Self.confirmedPicksKey)
            keptOnce = []
            saveKeptOnce()
            pickedOnce = [:]
            savePickedOnce()
            forgotten.forEach(UITextChecker.unlearnWord)
            saveKept([])
            saveCorrections([:])
            saveSpellings([:])
            saveRejected([:])
        }
        let removals = SharedStore.learnedWordRemovals
        if !removals.isEmpty {
            SharedStore.learnedWordRemovals = []
            forget(removals)
        }
        let corrections = SharedStore.learnedCorrectionRemovals
        if !corrections.isEmpty {
            SharedStore.learnedCorrectionRemovals = []
            corrections.forEach { unlearnCorrection(of: $0) }
        }
        savePersonal()
        mirrorLearnedWords()
    }

    /// Whether the keyboard learned `word` (or was told to keep it) and so can forget it.
    func isLearned(_ word: String) -> Bool {
        let lower = word.lowercased()
        if personal.counts(for: [word])[word] != nil { return true }
        if latinPersonal.values.contains(where: { $0.counts(for: [lower])[lower] != nil }) { return true }
        keptLock.lock(); defer { keptLock.unlock() }
        return keptWords[lower] != nil
    }

    /// Forget `word` now, from the word's own menu rather than the app's list.
    func forgetLearned(_ words: [String]) {
        forget(words)
        savePersonal()
        mirrorLearnedWords()
    }

    /// Drop `removals` from every store that learned them, so they stop being
    /// suggested, corrected to or kept.
    private func forget(_ removals: [String]) {
        personal.remove(Set(removals))
        latinPersonal.values.forEach { $0.remove(Set(removals.map { $0.lowercased() })) }
        SwipeEngine.shared.rebuild()
        unsavedLearns = 1
        removals.forEach(UITextChecker.unlearnWord)
        keptLock.lock()
        for word in removals { keptWords[word.lowercased()] = nil }
        keptForNow.subtract(removals.map { $0.lowercased() })
        let kept = Array(keptWords.values)
        let gone = Set(removals.map { $0.lowercased() })
        learnedCorrections = learnedCorrections.filter { !gone.contains($0.key) && !gone.contains($0.value.lowercased()) }
        let corrections = learnedCorrections
        learnedSpellings = learnedSpellings.compactMapValues { picks in
            let left = picks.filter { !gone.contains($0.key) }
            return left.isEmpty ? nil : left
        }
        let spellings = learnedSpellings
        keptLock.unlock()
        saveKept(kept)
        saveCorrections(corrections)
        saveSpellings(spellings)
        customPicks = customPicks.filter { Set($0.value.keys).isDisjoint(with: gone) }
        if let picks = UserDefaults.standard.dictionary(forKey: Self.confirmedPicksKey) as? [String: Int] {
            // Keyed "roman|word".
            UserDefaults.standard.set(picks.filter { pick in !gone.contains { pick.key.hasSuffix("|" + $0) } },
                                      forKey: Self.confirmedPicksKey)
        }
        keptOnce.subtract(removals.map { $0.lowercased() })
        saveKeptOnce()
        pickedOnce = pickedOnce.filter { !gone.contains($0.key) && !gone.contains($0.value) }
        savePickedOnce()
    
    }

    // MARK: - Backup

    private static let restoreAppliedKey = "keyboardRestoreCount"
    private static let touchModelFile = "touch-model.json"

    /// Every file of learned data, in the keyboard's own container.
    private static var learnedFiles: [URL] {
        ([personalURL] + LatinLanguage.allCases.map(personalURL) + [keptURL, correctionsURL, spellingsURL, rejectedURL])
            .compactMap { $0 }
    }

    /// Copy the learned data to the App Group for the app's backup, queued
    /// behind pending saves so it copies what they wrote. Skipped while a
    /// restore waits there unapplied. Needs Full Access.
    func backUpToAppGroup() {
        guard let folder = SharedStore.keyboardDataURL,
              UserDefaults.standard.integer(forKey: Self.restoreAppliedKey) == SharedStore.keyboardRestoreCount
        else { return }
        let touches = try? JSONEncoder().encode(touchModel)
        saveQueue.async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for url in Self.learnedFiles {
                let copy = folder.appendingPathComponent(url.lastPathComponent)
                if let data = try? Data(contentsOf: url) {
                    try? data.write(to: copy, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: copy)
                }
            }
            try? touches?.write(to: folder.appendingPathComponent(Self.touchModelFile), options: .atomic)
        }
    }

    /// Replace the learned data with what the app restored to the App Group.
    /// Main thread only.
    private func restoreFromAppGroup() {
        guard let folder = SharedStore.keyboardDataURL else { return }
        saveQueue.sync {}  // pending saves land first, so they can't overwrite the restore
        for url in Self.learnedFiles {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(url.lastPathComponent)) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
        personal.replace(with: Self.loadPersonal())
        for (language, store) in latinPersonal { store.replace(with: Self.loadPersonal(language)) }
        SwipeEngine.shared.rebuild()
        seenOnce = []
        unsavedLearns = 0
        keptLock.lock()
        let forgotten = Array(keptWords.values)
        keptWords = Self.loadKept()
        let kept = Array(keptWords.values)
        keptForNow = []
        learnedCorrections = Self.loadCorrections()
        learnedSpellings = Self.loadSpellings()
        rejectedCorrections = Self.loadRejected()
        keptLock.unlock()
        forgotten.forEach(UITextChecker.unlearnWord)
        kept.forEach(UITextChecker.learnWord)
        touchModel = (try? Data(contentsOf: folder.appendingPathComponent(Self.touchModelFile)))
            .flatMap { try? JSONDecoder().decode(TouchModel.self, from: $0) } ?? TouchModel()
        if let data = try? JSONEncoder().encode(touchModel) { UserDefaults.standard.set(data, forKey: Self.touchModelKey) }
    }

    // MARK: - Kept words

    private static var keptURL: URL? {
        personalURL?.deletingLastPathComponent().appendingPathComponent("kept-words.json")
    }

    private static func loadKept() -> [String: String] {
        guard let url = keptURL, let data = try? Data(contentsOf: url),
              let words = try? JSONDecoder().decode([String].self, from: data) else { return [:] }
        return Dictionary(words.map { ($0.lowercased(), $0) }, uniquingKeysWith: { _, last in last })
    }

    private func saveKept(_ words: [String]) {
        guard let url = Self.keptURL, let data = try? JSONEncoder().encode(words.sorted()) else { return }
        saveQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Remember that the user kept `word` over its auto-correction (undid
    /// the correction, or picked the word as typed), so it's never
    /// auto-corrected again and is offered as they type it. The spell
    /// checker learns it here too, so both stores are dropped together when
    /// the word is removed in the app — a word learned but not kept would
    /// stay accepted forever, with nothing to remove it from.
    /// The first keep of a word holds only until the keyboard is next shown
    /// (TypingRules.keepsForGood): a stray tap on the quoted word mustn't
    /// make a typo a word for good.
    /// Off when the user disables learning. Main thread only.
    func keep(_ word: String) {
        guard SharedStore.wordLearningEnabled, !word.isEmpty else { return }
        unlearnCorrection(of: word)
        keptLock.lock()
        let isKeptForGood = keptWords[word.lowercased()] != nil
        keptLock.unlock()
        if !isKeptForGood {
            let forGood = TypingRules.keepsForGood(word, keptOnce: &keptOnce)
            saveKeptOnce()
            if !forGood {
                keptLock.lock()
                keptForNow.insert(word.lowercased())
                keptLock.unlock()
                return
            }
        }
        UITextChecker.learnWord(word)
        keptLock.lock()
        keptForNow.remove(word.lowercased())
        let isNew = keptWords[word.lowercased()] != word
        keptWords[word.lowercased()] = word
        let words = Array(keptWords.values)
        keptLock.unlock()
        if isNew { saveKept(words) }
    }

    private func saveKeptOnce() {
        UserDefaults.standard.set(keptOnce.sorted(), forKey: Self.keptOnceKey)
    }

    private func savePickedOnce() {
        UserDefaults.standard.set(pickedOnce, forKey: Self.pickedOnceKey)
    }

    /// Words kept once go back to being corrected (keep).
    func forgetKeptForNow() {
        keptLock.lock()
        keptForNow = []
        keptLock.unlock()
    }

    // MARK: - Learned corrections

    private static var correctionsURL: URL? {
        personalURL?.deletingLastPathComponent().appendingPathComponent("learned-corrections.json")
    }

    private static func loadCorrections() -> [String: String] {
        guard let url = correctionsURL, let data = try? Data(contentsOf: url),
              let corrections = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return corrections
    }

    private func saveCorrections(_ corrections: [String: String]) {
        guard let url = Self.correctionsURL, let data = try? JSONEncoder().encode(corrections) else { return }
        saveQueue.async { [self] in
            mirrorCorrections(corrections)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Forget what the user's picks taught `typed` is corrected to: they
    /// went back on it, so the pick was a mistake. The word they had picked
    /// goes back to its ordinary place in the bar, and picking it again
    /// teaches it again. Main thread only.
    private func unlearnCorrection(of typed: String) {
        keptLock.lock()
        let unlearned = learnedCorrections.removeValue(forKey: typed.lowercased()) != nil
        let corrections = learnedCorrections
        keptLock.unlock()
        if unlearned { saveCorrections(corrections) }
    }

    /// Whether to go ahead with the auto-correction of `typed`, which ends
    /// `before`, to `correction`. Not when it's a learned one the user just
    /// deleted here to type `typed` again: they've gone back on it.
    /// Main thread only.
    func confirmsCorrection(_ correction: String, of typed: String, before: String) -> Bool {
        let head = String(before.dropLast(typed.count))
        keptLock.lock()
        let isLearned = learnedCorrections[typed.lowercased()]?.lowercased() == correction.lowercased()
        let isRetyped = isLearned && TypingRules.isRetyped(typed, after: head, lastFix: lastLearnedFix.map { ($0.head, $0.typed) })
        lastLearnedFix = isLearned && !isRetyped ? (head, typed, correction) : nil
        keptLock.unlock()
        if isRetyped { reject(correction, of: typed) }
        return !isRetyped
    }

    /// Note the text before the cursor: once the text a learned correction
    /// followed is gone (the message sent), the same words are new ones, not
    /// a retype.
    func noteText(_ before: String) {
        keptLock.lock(); defer { keptLock.unlock() }
        if let last = lastLearnedFix, !before.hasPrefix(last.head) { lastLearnedFix = nil }
    }

    private static var spellingsURL: URL? {
        personalURL?.deletingLastPathComponent().appendingPathComponent("learned-spellings.json")
    }

    private static func loadSpellings() -> [String: [String: Int]] {
        guard let url = spellingsURL, let data = try? Data(contentsOf: url),
              let spellings = try? JSONDecoder().decode([String: [String: Int]].self, from: data) else { return [:] }
        return spellings
    }

    private func saveSpellings(_ spellings: [String: [String: Int]]) {
        guard let url = Self.spellingsURL, let data = try? JSONEncoder().encode(spellings) else { return }
        saveQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// How often the user picked `word` for the roman spelling `roman`
    /// (lowercased) where no stored spelling gives it.
    private func learnedPicks(of word: String, for roman: String) -> Int {
        keptLock.lock(); defer { keptLock.unlock() }
        return learnedSpellings[roman]?[word] ?? 0
    }

    /// Remember that the user picked `word` from the bar for the misspelling
    /// `typed`, so auto-correction turns `typed` into it from now on (tesy →
    /// test after one pick). A misspelling they had kept is kept no longer.
    /// `typed` being a real word (`isRealWord`, Its → It's) takes a second
    /// pick of the same word (TypingRules.learnsRealWordPick).
    /// Off when the user disables learning. Main thread only.
    func learnCorrection(of typed: String, as word: String, isRealWord: Bool = false) {
        guard SharedStore.wordLearningEnabled, !typed.isEmpty, !word.isEmpty else { return }
        // Picking another word goes back on the one picked before.
        if let old = learnedCorrection(of: typed), old.lowercased() != word.lowercased() { unlearnCorrection(of: typed) }
        guard appliesLearned(word, to: typed) else { return }
        if isRealWord {
            let learns = TypingRules.learnsRealWordPick(typed, as: word, pickedOnce: &pickedOnce)
            savePickedOnce()
            guard learns else { return }
        }
        let key = typed.lowercased()
        let stored = TypingRules.learnedForm(of: word, for: typed)
        unkeep(typed)
        keptLock.lock()
        let isNew = learnedCorrections[key] != stored
        learnedCorrections[key] = stored
        let corrections = learnedCorrections
        let wasRejected = rejectedCorrections[key]?.remove(stored.lowercased()) != nil
        let rejected = rejectedCorrections
        keptLock.unlock()
        if wasRejected { saveRejected(rejected) }
        if isNew { saveCorrections(corrections) }
    }

    /// Take back a keep of `typed`: the user picked something else for it.
    /// Main thread only, without `keptLock`.
    private func unkeep(_ typed: String) {
        let key = typed.lowercased()
        keptLock.lock()
        let unkept = keptWords.removeValue(forKey: key)
        keptForNow.remove(key)
        let words = Array(keptWords.values)
        keptLock.unlock()
        if keptOnce.remove(key) != nil { saveKeptOnce() }
        if let unkept {
            UITextChecker.unlearnWord(unkept)
            saveKept(words)
        }
    }

    /// Learn where the user tapped the keys of a word they committed as
    /// tapped: each tap with the drawn centre of its key. Off when the user
    /// disables learning. Main thread only.
    func learnTouches(_ taps: [(letter: Unicode.Scalar, point: CGPoint)], centres: [Unicode.Scalar: CGPoint],
                      pitch: CGFloat) {
        guard SharedStore.wordLearningEnabled else { return }
        for tap in taps {
            guard let centre = centres[tap.letter] else { continue }
            touchModel.record(tap.letter, tap: tap.point, centre: centre, pitch: pitch)
        }
        if let data = try? JSONEncoder().encode(touchModel) { UserDefaults.standard.set(data, forKey: Self.touchModelKey) }
    }

    /// Remember that the user undid the auto-correction of `typed` to
    /// `correction`, so it isn't made again; other corrections of `typed`
    /// still may be. One their own pick had taught is unlearned. Off when the
    /// user disables learning. Main thread only.
    func reject(_ correction: String, of typed: String) {
        guard SharedStore.wordLearningEnabled, !typed.isEmpty, !correction.isEmpty else { return }
        unlearnCorrection(of: typed)
        keptLock.lock()
        let isNew = rejectedCorrections[typed.lowercased(), default: []].insert(correction.lowercased()).inserted
        let rejected = rejectedCorrections
        keptLock.unlock()
        if isNew { saveRejected(rejected) }
    }

    /// Whether the user undid the auto-correction of `typed` to `correction`.
    func isRejected(_ correction: String, of typed: String) -> Bool {
        keptLock.lock(); defer { keptLock.unlock() }
        return rejectedCorrections[typed.lowercased()]?.contains(correction.lowercased()) == true
    }

    private static var rejectedURL: URL? {
        personalURL?.deletingLastPathComponent().appendingPathComponent("rejected-corrections.json")
    }

    private static func loadRejected() -> [String: Set<String>] {
        guard let url = rejectedURL, let data = try? Data(contentsOf: url),
              let rejected = try? JSONDecoder().decode([String: Set<String>].self, from: data) else { return [:] }
        return rejected
    }

    private func saveRejected(_ rejected: [String: Set<String>]) {
        guard let url = Self.rejectedURL, let data = try? JSONEncoder().encode(rejected) else { return }
        saveQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// The word the user picked for the misspelling `typed`, if any.
    func learnedCorrection(of typed: String) -> String? {
        keptLock.lock()
        let word = learnedCorrections[typed.lowercased()]
        keptLock.unlock()
        return word.map(withoutSentenceCapital)
    }

    /// `word` without a capital the bar gave it at a sentence start (com
    /// picked as Come there is come mid-sentence), unless the dictionary
    /// writes it so (Kobe). One learned half in capitals (aN, uSA) is read
    /// as the dictionary writes it. Unchanged until the Latin trees are built.
    private func withoutSentenceCapital(_ word: String) -> String {
        let isHalfCapital = TypingRules.isHalfCapital(word)
        guard isHalfCapital || word.first?.isUppercase == true && word != word.uppercased() else { return word }
        let lower = word.lowercased()
        stateLock.lock()
        let trees = SharedStore.latinLanguages.compactMap { latin[$0] }
        stateLock.unlock()
        let special = trees.lazy.compactMap { $0.specialCases[lower] }.first { !$0.isEmpty }
        if isHalfCapital, let special { return special }
        guard !trees.isEmpty, special == nil,
              SharedStore.latinLanguages.contains(where: { count(of: lower, in: $0) > 0 })
        else { return word }
        return isHalfCapital ? lower : word.prefix(1).lowercased() + word.dropFirst()
    }

    /// Whether the user kept `word` (in any capitalisation) over an
    /// auto-correction.
    func isKept(_ word: String) -> Bool {
        keptLock.lock(); defer { keptLock.unlock() }
        return keptWords[word.lowercased()] != nil || keptForNow.contains(word.lowercased())
    }

    /// Whether `span` is part of something the user kept. Khmer runs on
    /// without spaces, so one kept auto-correction can hold several typos.
    func isKept(inside span: String) -> Bool {
        let lower = span.lowercased()
        keptLock.lock(); defer { keptLock.unlock() }
        return keptWords.keys.contains { $0.contains(lower) } || keptForNow.contains { $0.contains(lower) }
    }

    /// Kept words that extend `prefix` (case-insensitively), shortest first.
    func keptCompletions(prefix: String) -> [String] {
        let lower = prefix.lowercased()
        keptLock.lock(); defer { keptLock.unlock() }
        return keptWords.filter { $0.key != lower && $0.key.hasPrefix(lower) }
            .map { $0.value }.sorted { ($0.count, $0) < ($1.count, $1) }
    }

    private func buildTreesInBackground() {
        guard let dictionary, !building else { return }
        building = true
        let mappingsVersion = SharedStore.customMappingsVersion
        let layout = SharedStore.selectedLayout
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            // Khmer words feed the Khmer tree; their romanisations (the `other`
            // column) feed the roman→Khmer tree, mapping each romanisation back
            // to its Khmer word.
            let khmerTable = Levenshtein.table(khmerLayout: layout)
            let khmer = BKTree(table: khmerTable)
            let roman = BKTree()
            var romanEntries: [(roman: String, word: String)] = []
            var khmerCounts: [String: Int] = [:]
            var maxWordScalars = 1
            dictionary.forEachUnigram(lang: AkkharaDictionary.langKhmer) { word, other, count in
                khmer.add(word, other: "")
                khmerCounts[word] = count
                maxWordScalars = max(maxWordScalars, word.unicodeScalars.count)
                if !other.isEmpty {
                    for variant in other.split(separator: ",") {
                        let romanized = variant.trimmingCharacters(in: .whitespaces).lowercased()
                        if !romanized.isEmpty {
                            roman.add(romanized, other: word)
                            romanEntries.append((romanized, word))
                        }
                    }
                }
            }
            // Known misspellings stay findable, as their standard form
            // (KhmerAutocorrect.analyze, specialCases below), so a typo of one
            // (ដូល្លា for ដុល្លា) still reaches the standard ដុល្លារ.
            for misspelling in KhmerAutocorrect.knownMisspellings.keys where khmerCounts[misspelling] == nil {
                khmer.add(misspelling, other: "")
            }
            // User-defined mappings from the container app (Android's
            // SpellCorrector.addKhmerWord): joins both trees and the segmenter.
            var customRoman: [String: String] = [:]
            for saved in SharedStore.customMappings {
                // One taught with a zero-width space would insert it too.
                let mapping = CustomMapping(khmer: saved.khmer.replacingOccurrences(of: "\u{200B}", with: ""),
                                            roman: saved.roman)
                khmer.add(mapping.khmer, other: "")
                khmerCounts[mapping.khmer] = max(khmerCounts[mapping.khmer] ?? 0, 500)
                maxWordScalars = max(maxWordScalars, mapping.khmer.unicodeScalars.count)
                let romanized = mapping.roman.trimmingCharacters(in: .whitespaces).lowercased()
                if !romanized.isEmpty {
                    roman.add(romanized, other: mapping.khmer)
                    romanEntries.append((romanized, mapping.khmer))
                    customRoman[romanized] = mapping.khmer
                }
            }
            // Likely spellings nobody stored (ml/roman2khmer/spelling/g2p.py):
            // "roman<TAB>word<TAB>P(roman | word)" per line. They join the
            // roman tree so typos of them are found too.
            var generated: [(roman: String, word: String, probability: Double)] = []
            if let url = EngineResources.url(forResource: "RomanSpellings", withExtension: "tsv"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    let fields = line.split(separator: "\t")
                    guard fields.count == 3, let probability = Double(fields[2]) else { continue }
                    let spelling = String(fields[0]), word = String(fields[1])
                    roman.add(spelling, other: word)
                    generated.append((spelling, word, probability))
                }
            }
            let romanRanker = RomanRanker(entries: romanEntries, generated: generated,
                                          literalOnly: dictionary.literalRomanSpellings(),
                                          suggestionOnly: dictionary.suggestionOnlyRomanSpellings(),
                                          counts: khmerCounts)
            // Words auto-correction leaves alone though the dictionary lacks
            // them: Khmer Dictionary 2022 headwords, names, variant spellings
            // (tools/khmer_ngrams/grow_vocab.py). Not dictionary words: as
            // words the segmenter would cut typos with them.
            var foldedKhmer = Set(khmerCounts.keys.map(KhmerAutocorrect.fold))
            if let url = EngineResources.url(forResource: "KhmerWords", withExtension: "txt"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    foldedKhmer.insert(KhmerAutocorrect.fold(String(line)))
                }
            }
            // The segmenter alone reads known misspellings as words (counted as
            // their standard form), so standardize finds them whole: an
            // unknown អោយ would merge with a typo beside it (ធ្ចើអោយ).
            var segmenterCounts = khmerCounts
            for (misspelling, standard) in KhmerAutocorrect.knownMisspellings where segmenterCounts[misspelling] == nil {
                segmenterCounts[misspelling] = khmerCounts[standard] ?? 1
            }
            let segmenter = KhmerSegmenter(counts: segmenterCounts,
                                           maxWordScalars: maxWordScalars,
                                           ml: MLWordSegmenter()?.segment)
            let slips = EngineResources.url(forResource: "KhmerSlips", withExtension: "tsv")
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
                .map { KhmerAutocorrect.SlipModel(tsv: $0, table: khmerTable) }
            DispatchQueue.main.async {
                let set = TreeSet(khmer: khmer, roman: roman, romanRanker: romanRanker,
                                  segmenter: segmenter,
                                  customRoman: customRoman, foldedKhmer: foldedKhmer, slips: slips)
                self.stateLock.lock()
                self.treeSet = set
                self.stateLock.unlock()
                self.builtMappingsVersion = mappingsVersion
                self.builtKhmerLayout = layout
                self.building = false
                self.ready = true
                let observers = self.readyObservers
                self.readyObservers = []
                observers.forEach { $0() }
            }
        }
    }

    // MARK: - Correction

    /// Ranked correction candidates for `word`. While the trees are still
    /// building (the first seconds after each extension launch), Latin input
    /// falls back to an exact roman-prefix lookup; Khmer input is covered by
    /// the prefix completions the suggestion provider adds separately.
    /// `isCancelled` lets a superseded request abandon between tree searches.
    /// `languages` are the Latin languages to correct in, leading one first.
    /// `sentence` is the text of the sentence before `word`, for the Khmer
    /// model's ranking of roman input.
    func correct(word: String, language: KeyboardLanguage, languages: [LatinLanguage],
                 prevOne: String, prevTwo: String, isStartSentence: Bool, sentence: String? = nil,
                 isCancelled: () -> Bool = { false }) -> [String] {
        guard !word.isEmpty, let dictionary else { return [] }
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees else {
            if let first = word.first, !CorrectionRanker.isKhmer(first), SharedStore.romanCorrectionEnabled {
                return dictionary.romanCompletions(prefix: Self.romanKey(word), limit: 6)
            }
            return []
        }

        let tolerance = Self.tolerance(for: word)

        if CorrectionRanker.isKhmer(word.first!) {
            return CorrectionRanker.rank(dictionary: dictionary, tree: trees.khmer,
                                         misspelling: KhmerAutocorrect.normalize(word),
                                         lang: AkkharaDictionary.langKhmer,
                                         tolerance: tolerance, prevOne: prevOne, prevTwo: prevTwo,
                                         isStartSentence: isStartSentence,
                                         specialCases: KhmerAutocorrect.knownMisspellings)
        } else {
            // Latin input: interleave roman→Khmer transliterations with
            // corrections in the Latin languages, 2 roman then 2 Latin —
            // matching the Android SpellCorrector. Roman is gated by its
            // toggle, each Latin language by being in the user's list.
            //
            // Roman→Khmer: the user's custom mapping (behind a word since
            // picked over it), then RomanRanker's dictionary ranking.
            let lower = Self.romanKey(word)
            var romanOut: [String] = []
            if SharedStore.romanCorrectionEnabled {
                if let custom = trees.customRoman[lower] {
                    let override = TypingRules.customOverride(for: lower, picks: customPicks)
                    romanOut = [override, custom].compactMap { $0 }
                }
                for candidate in rankRoman(lower, trees: trees, dictionary: dictionary,
                                           prevOne: prevOne, prevTwo: prevTwo,
                                           isStartSentence: isStartSentence, sentence: sentence)
                where !romanOut.contains(candidate.word) {
                    romanOut.append(candidate.word)
                }
            }
            if isCancelled() { return [] }
            // The sentence's language first, the others behind it.
            let latinOut = typingSignposter.withIntervalSignpost("Latin corrections", "\(word.count) letters") {
                languages.map {
                    latinCorrections(word: word, language: $0, prevOne: prevOne, prevTwo: prevTwo,
                                     isStartSentence: isStartSentence, tolerance: Self.latinTolerance(for: word))
                }.reduce([]) { interleave($0, $1) }
            }
            // Latin leads once the sentence is being kept in Latin.
            return TypingRules.isLatinContext(previous: [prevOne, prevTwo])
                ? interleave(latinOut, romanOut) : interleave(romanOut, latinOut)
        }
    }

    /// Corrections of the Latin `word` in `language`, best first by the
    /// preceding words. By default this is auto-correction's pool: at most
    /// two typos away (one for a two-letter word), and just `word` when the
    /// pick isn't ahead (LatinRanker.autocorrectMargin); the bar
    /// passes its own wider `tolerance`. Empty until that language's tree is
    /// built.
    func latinCorrections(word: String, language: LatinLanguage, prevOne: String, prevTwo: String,
                          isStartSentence: Bool, tolerance: Int? = nil, taps: LatinRanker.Taps? = nil,
                          fit: (([String]) -> [String: Double])? = nil) -> [String] {
        guard let dictionary else { return [] }
        stateLock.lock()
        let trees = latin[language]
        stateLock.unlock()
        guard let trees else { return [] }
        return LatinRanker.corrections(dictionary: dictionary, tree: trees.tree, misspelling: word.lowercased(),
                                       lang: language.dbLang,
                                       tolerance: tolerance ?? LatinRanker.autocorrectMaxTypos(for: word),
                                       maxTypos: tolerance == nil ? LatinRanker.autocorrectMaxTypos(for: word) : nil,
                                       margin: tolerance == nil ? LatinRanker.autocorrectMargin : nil,
                                       prevOne: prevOne, prevTwo: prevTwo,
                                       isStartSentence: isStartSentence, specialCases: trees.specialCases,
                                       taps: taps, fit: fit)
    }

    /// The word in `language` to replace the real word `word` with, when the
    /// words before rule it out (CorrectionRanker.realWordCorrection). Nil
    /// until that language's tree is built.
    func realWordCorrection(word: String, language: LatinLanguage, prevOne: String, prevTwo: String,
                            twinsOnly: Bool = false) -> String? {
        guard let dictionary else { return nil }
        stateLock.lock()
        let trees = latin[language]
        stateLock.unlock()
        guard let trees else { return nil }
        return CorrectionRanker.realWordCorrection(dictionary: dictionary, tree: trees.tree, word: word,
                                                   prevOne: prevOne, prevTwo: prevTwo, lang: language.dbLang,
                                                   others: SharedStore.latinLanguages.filter { $0 != language }.map(\.dbLang),
                                                   specialCases: trees.specialCases, twinsOnly: twinsOnly)
    }

    /// How often the dictionary of `language` has seen `word` (0: never).
    func count(of word: String, in language: LatinLanguage) -> Int {
        let lower = word.lowercased()
        return dictionary?.counts(for: [lower], gram: 1, lang: language.dbLang)[lower] ?? 0
    }

    /// A word in dictated text that may be misheard, and what it may have been.
    struct DoubtfulWord {
        var range: NSRange
        var alternatives: [String]
        /// How much likelier (in log) the Khmer model finds the first alternative in the
        /// sentence than what was heard; 0 when it isn't the model's doubt.
        var gain: Double = 0
        /// Where the model's alternative came from: "near" (spelled alike), "joined" (two
        /// words read as one) or "expected" (the model's own guess, sounding alike).
        var source = ""
    }

    /// The words of dictated `text` worth a second look, for the panel to underline: Khmer the
    /// dictionary doesn't know (variants and names it lists are fine) that is near a word it
    /// does know, known misspellings, words with a character the voice model was `unsure`
    /// of, even real ones, and real words the Khmer model finds the sentence rules out
    /// (ជូនកើល → ជួនកាល). What the model nearly heard first (when it's a word), then the
    /// nearest, the same length, the commoner. Empty until the trees are built.
    /// How much likelier (in log) the Khmer model must find a near word than what was
    /// dictated to doubt it, and how many near words it weighs.
    static let misheard = log(100.0)
    static let misheardCandidates = 16
    /// What a word the model expects (not one near what was heard) must clear on top: 200×
    /// in all. គាប់ → ក៏ in ធ្វើអ្វីគាប់ពិបាកដែរ gains 5.6; ផ្សារថ្ងៃ → ថ្មី, which was right, 4.7.
    static let misheardExpected = log(2.0)

    /// Whether `a` and `b` open with the same consonant sound: the same letter, or its pair in
    /// the other series (ក គ, ច ជ, ត ទ …), which Khmer speech tells apart only by the vowel.
    static func soundsAlike(_ a: String, _ b: String) -> Bool {
        guard let x = a.unicodeScalars.first, let y = b.unicodeScalars.first else { return false }
        func sound(_ c: Unicode.Scalar) -> Unicode.Scalar { consonantSounds[c] ?? c }
        return sound(x) == sound(y)
    }

    private static let consonantSounds: [Unicode.Scalar: Unicode.Scalar] = [
        "គ": "ក", "ឃ": "ខ", "ជ": "ច", "ឈ": "ឆ", "ឌ": "ដ", "ឍ": "ឋ", "ណ": "ន", "ទ": "ត", "ធ": "ថ", "ព": "ប", "ភ": "ផ",
    ]

    func doubtfulWords(in text: String, unsure: [DictationLink.Unsure] = []) -> [DoubtfulWord] {
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees, let dictionary else { return [] }
        let ns = text as NSString
        // Khmer letters and signs; its punctuation (។ ៗ …), spaces and anything else split the runs.
        let runs = try! NSRegularExpression(pattern: "[\\u1780-\\u17D3\\u17DD]+")
        var doubts: [DoubtfulWord] = []
        for run in runs.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var location = run.range.location
            let segments = trees.segmenter.dictionarySegments(of: ns.substring(with: run.range), whole: true)
            let runStart = doubts.count
            var ranges: [NSRange] = []
            for segment in segments {
                let range = NSRange(location: location, length: (segment.text as NSString).length)
                location += range.length
                ranges.append(range)
                guard !isKept(segment.text) else { continue }
                if let standard = KhmerAutocorrect.knownMisspellings[segment.text] {
                    doubts.append(DoubtfulWord(range: range, alternatives: [standard]))
                    continue
                }
                let spots = unsure.filter { NSLocationInRange($0.range.location, range) && NSMaxRange($0.range) <= NSMaxRange(range) }
                var alternatives: [String] = []
                for spot in spots where !spot.instead.isEmpty {
                    let at = NSRange(location: spot.range.location - range.location, length: spot.range.length)
                    let word = (segment.text as NSString).replacingCharacters(in: at, with: spot.instead)
                    if word != segment.text, !alternatives.contains(word), trees.foldedKhmer.contains(KhmerAutocorrect.fold(word)) { alternatives.append(word) }
                }
                if segment.isUnknown, !trees.foldedKhmer.contains(KhmerAutocorrect.fold(segment.text)) {
                    let near = trees.khmer.search(Array(segment.text.unicodeScalars), tolerance: KhmerAutocorrect.searchTolerance)
                    let counts = dictionary.counts(for: near.map(\.word), lang: AkkharaDictionary.langKhmer)
                    let length = segment.text.unicodeScalars.count
                    let ranked = near.sorted {
                        ($0.distance, $0.word.unicodeScalars.count == length ? 0 : 1, -(counts[$0.word] ?? 0))
                            < ($1.distance, $1.word.unicodeScalars.count == length ? 0 : 1, -(counts[$1.word] ?? 0))
                    }
                    let limit = alternatives.count + 3
                    for word in ranked.map(\.word) where !alternatives.contains(word) && alternatives.count < limit { alternatives.append(word) }
                }
                if !alternatives.isEmpty || !spots.isEmpty { doubts.append(DoubtfulWord(range: range, alternatives: alternatives)) }
            }
            // The Khmer model reads the sentence for words heard as other real ones
            // (ជូនកើល for ជួនកាល): one or two words are doubted when a word near them,
            // one misheard sign per word, fits the sentence `misheard` likelier per word.
            guard let model = NeuralLM.khmer else { continue }
            let doubted = doubts[runStart...].map(\.range)
            // A chunk no word covers is "<unk>" to the model, which anything beats.
            let free = { (i: Int) in
                segments.indices.contains(i) && !segments[i].isUnknown && !doubted.contains(ranges[i]) && !self.isKept(segments[i].text)
            }
            let tokens = segments.map { $0.isUnknown ? "<unk>" : KhmerAutocorrect.knownMisspellings[$0.text] ?? $0.text }
            let before = khmerModelTokens(in: ns.substring(to: run.range.location), segmenter: trees.segmenter)
            let after = khmerModelTokens(in: ns.substring(from: NSMaxRange(run.range)), segmenter: trees.segmenter).first
            // The model's guess at each word, the word after the run, and past it; and how well
            // each heard word (and the word after the run) fits.
            let heard = tokens + (after.map { [$0] } ?? [])
            guard let guesses = model.guesses(along: heard, after: before) else { continue }
            let heardFit = heard.indices.map { guesses[$0](heard[$0]) }
            // Words one misheard sign from each heard one (keyboard costs: a sign that isn't a
            // neighbouring key costs 2), the same length give or take a sign.
            var nearby: [Int: [String]] = [:]
            func near(_ i: Int) -> [String] {
                if let words = nearby[i] { return words }
                let heard = segments[i].text, length = heard.unicodeScalars.count
                let words = trees.khmer.search(Array(heard.unicodeScalars), tolerance: 2)
                    .filter { $0.word != heard && abs($0.word.unicodeScalars.count - length) <= 1 }
                    .sorted { $0.distance < $1.distance }.prefix(Self.misheardCandidates).map(\.word)
                nearby[i] = words
                return words
            }
            // What the heard words, and the word after them, score.
            func heardScore(_ span: [Int]) -> Double {
                let last = span.last! + 1
                return span.map { heardFit[$0] }.reduce(0, +) + (last < heardFit.count ? heardFit[last] : 0)
            }
            var taken = Set<Int>()
            for i in segments.indices where free(i) && !taken.contains(i) {
                // Readings of the words from i - 1 or i, all after the same words.
                var readings: [(span: [Int], word: String, expected: Bool)] = []
                for span in [[i - 1, i], [i, i + 1], [i]] where span.allSatisfy({ free($0) && !taken.contains($0) }) {
                    // No word the model could put here beats what was heard by enough: nothing to search.
                    guard guesses[span[0]].best - heardScore(span) > Self.misheard * Double(span.count) else { continue }
                    let heard = span.map { segments[$0].text }.joined()
                    // Two words read as one: each as heard or a near word, joined.
                    let words = span.count == 1 ? near(span[0])
                        : near(span[0]).flatMap { a in near(span[1]).map { a + $0 } } + near(span[0]).map { $0 + segments[span[1]].text }
                            + near(span[1]).map { segments[span[0]].text + $0 }
                    var seen = Set<String>()
                    // A word heard as another that starts alike (គាប់ for ក៏): the words the model
                    // expects here that open with the same consonant sound, about as long.
                    let expected = span.count > 1 ? [] : guesses[i].top(Self.misheardCandidates * 4)
                        .filter { Self.soundsAlike($0, heard) && abs($0.unicodeScalars.count - heard.unicodeScalars.count) <= 2 }
                    readings += words.filter { $0 != heard && model.knows($0) && seen.insert($0).inserted }.map { (span, $0, false) }
                        + expected.filter { $0 != heard && seen.insert($0).inserted }.map { (span, $0, true) }
                }
                for start in Set(readings.map { $0.span[0] }).sorted() {
                    func needed(_ reading: (span: [Int], word: String, expected: Bool)) -> Double {
                        Self.misheard * Double(reading.span.count) + (reading.expected ? Self.misheardExpected : 0)
                    }
                    // A reading scores at most its own word's fit (the next word's is at most 1):
                    // those that can't clear the bar on that alone skip the batched step.
                    let context = before + tokens[..<start]
                    let group = readings.filter { $0.span[0] == start && guesses[start]($0.word) - heardScore($0.span) > needed($0) }
                    guard !group.isEmpty else { continue }
                    // The word after each reading: the run's next, the text's after it, or none.
                    let next = group.map { reading -> String? in
                        let last = reading.span.last! + 1
                        return last < tokens.count ? tokens[last] : last < heardFit.count ? after : nil
                    }
                    guard let fits = model.logProbs(of: group.map(\.word), followedBy: next, after: context) else { continue }
                    let gains = zip(group, fits).map { reading, fit in fit - heardScore(reading.span) }
                    let likelier = group.indices.filter { gains[$0] > needed(group[$0]) }
                        .sorted { gains[$0] > gains[$1] }
                    let best = likelier.first.map { top in
                        (span: group[top].span, words: likelier.filter { group[$0].span == group[top].span }.map { group[$0].word },
                         gain: gains[top], source: group[top].expected ? "expected" : group[top].span.count > 1 ? "joined" : "near") }
                    guard let best, best.span.allSatisfy({ !taken.contains($0) }) else { continue }
                    doubts.append(DoubtfulWord(range: NSUnionRange(ranges[best.span[0]], ranges[best.span.last!]),
                                               alternatives: Array(best.words.prefix(3)), gain: best.gain, source: best.source))
                    taken.formUnion(best.span)
                }
            }
        }
        return doubts.sorted { $0.range.location < $1.range.location }
    }

    /// The experimental combined gate contributes review choices, never an edit.
    /// Missing models, stale phrase offsets or malformed evidence simply contribute none.
    func experimentalDictationSuggestions(in text: String, evidence: [DictationReviewEvidence]) -> [DoubtfulWord] {
        guard SharedStore.experimentalDictationSuggestions else { return [] }
        stateLock.lock(); let trees = treeSet; stateLock.unlock()
        guard let trees, let model = NeuralLM.khmer else { return [] }
        let ns = text as NSString
        var result: [DoubtfulWord] = []
        for phrase in evidence.prefix(32) {
            guard phrase.start >= 0, phrase.start <= ns.length,
                  phrase.text.utf16.count <= ns.length - phrase.start, phrase.text.unicodeScalars.count <= 1000,
                  ns.substring(with: NSRange(location: phrase.start, length: phrase.text.utf16.count)) == phrase.text,
                  phrase.candidates.count <= 32,
                  phrase.candidates.allSatisfy({ $0.text.unicodeScalars.count <= 1000 && $0.acoustic.isFinite }) else { continue }
            // Segment original script runs without normalizing away source offsets.
            var words: [NSRange] = [], run = "", runStart = 0, location = 0, kind: Bool?
            func flush() {
                guard !run.isEmpty else { return }
                if kind == true {
                    var at = runStart
                    for piece in trees.segmenter.dictionarySegments(of: run, whole: true) {
                        words.append(NSRange(location: at, length: piece.text.utf16.count)); at += piece.text.utf16.count
                    }
                } else { words.append(NSRange(location: runStart, length: run.utf16.count)) }
                run = ""
            }
            for scalar in phrase.text.unicodeScalars {
                defer { location += scalar.utf16.count }
                if DictationReviewGate.clean(String(scalar)).isEmpty { flush(); kind = nil; continue }
                let khmer = (0x1780...0x17D3).contains(scalar.value) || [0x17D7, 0x17DC, 0x17DD].contains(scalar.value)
                if kind != khmer { flush(); kind = khmer }
                if run.isEmpty { runStart = location }; run.unicodeScalars.append(scalar)
            }
            flush()
            let readings = phrase.candidates.map { candidate in
                candidate.text.components(separatedBy: CharacterSet(charactersIn: ".?!។៕៘៚\n"))
                    .map { khmerModelTokens(in: $0, segmenter: trees.segmenter, whole: true) }.filter { !$0.isEmpty }
            }
            guard let scores = model.sentenceScores(readings) else { continue }
            for suggestion in DictationReviewGate.suggestions(phrase, words: words, neural: scores) {
                result.append(DoubtfulWord(range: suggestion.range, alternatives: [suggestion.replacement], source: "experimental"))
            }
        }
        return result
    }

    #if DEBUG
    /// Scores dictated transcripts for tuning the model's doubts (`misheard`, `misheardExpected`):
    /// each line "id<TAB>text" of dictation-eval.tsv in the App Group, once the trees are
    /// built, adds a line "id<TAB>location<TAB>length<TAB>first alternative<TAB>gain" per
    /// doubt of the model's to dictation-eval-out.tsv, then "id<TAB>scored"; "done" at the
    /// end. tools/dictation_eval.py.
    func runDictationEval() {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID)
        else { return }
        let inputURL = folder.appendingPathComponent("dictation-eval.tsv")
        let output = folder.appendingPathComponent("dictation-eval-out.tsv")
        guard let input = try? String(contentsOf: inputURL, encoding: .utf8) else { return }
        // Resumable: a keyboard killed midway (memory, a new instance) leaves what it scored.
        let scored = Set(((try? String(contentsOf: output, encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { $0.hasSuffix("\tscored") ? String($0.dropLast(7)) : nil })
        if !FileManager.default.fileExists(atPath: output.path) { FileManager.default.createFile(atPath: output.path, contents: nil) }
        notifyWhenReady {
            DispatchQueue.global(qos: .userInitiated).async {
                // One keyboard at a time; the lock goes with the process.
                let lock = open(folder.appendingPathComponent("dictation-eval.lock").path, O_CREAT | O_RDWR, 0o644)
                guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { return }
                guard let handle = try? FileHandle(forWritingTo: output) else { return }
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                for line in input.split(separator: "\n") {
                    let fields = line.split(separator: "\t", maxSplits: 1).map(String.init)
                    guard fields.count == 2, !scored.contains(fields[0]) else { continue }
                    var lines: [String] = []
                    autoreleasepool {
                        for doubt in self.doubtfulWords(in: fields[1]) where doubt.gain > 0 {
                            lines.append([fields[0], "\(doubt.range.location)", "\(doubt.range.length)", doubt.alternatives[0],
                                          String(format: "%.2f", doubt.gain), doubt.source].joined(separator: "\t"))
                        }
                    }
                    lines.append(fields[0] + "\tscored")
                    try? handle.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
                }
                try? handle.write(contentsOf: Data("done\n".utf8))
                try? FileManager.default.removeItem(at: inputURL)
            }
        }
    }
    #endif

    /// The auto-correction of the spaceless Khmer run `run`, as (typed span,
    /// correction), or nil to leave it as typed: the run mended
    /// (KhmerAutocorrect.mend) and its known misspellings standardized, then
    /// its typos fixed. `prevOne` and `prevTwo` are the words before the
    /// run; spans `isKept` are left alone. Nil until
    /// the trees are built. `settled`: as you type (KhmerAutocorrect.correctRun),
    /// and only a fix that shows, never a mend alone.
    func khmerAutocorrection(run: String, prevOne: String, prevTwo: String, settled: Bool = false,
                             isKept: (String) -> Bool) -> (word: String, correction: String)? {
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees, let dictionary else { return nil }
        let mended = KhmerAutocorrect.mend(run) { trees.segmenter.dictionarySegments(of: $0) }
        let (standard, segments) = KhmerAutocorrect.standardize(
            run: mended, segments: trees.segmenter.dictionarySegments(of: mended), settled: settled, isKept: isKept)
        // ponytail: every unknown chunk costs a few tree searches and queries
        // per keystroke; cache by prefix if long runs of names feel slow.
        let fixed = KhmerAutocorrect.correctRun(run: standard, segments: segments, settled: settled,
                                                slips: trees.slips, isKept: isKept) { prefix, segments, next in
            KhmerAutocorrect.analyze(
                run: prefix, segments: segments,
                prevOne: prevOne, prevTwo: prevTwo, next: next,
                maxWordScalars: trees.segmenter.maxWordScalars,
                isVariantOfKnown: { trees.foldedKhmer.contains($0) },
                search: { query in
                    trees.khmer.search(Array(query.unicodeScalars), tolerance: KhmerAutocorrect.searchTolerance)
                        .map { ($0.word, $0.distance) }
                },
                ngramCounts: { dictionary.counts(for: $0, gram: $1, lang: AkkharaDictionary.langKhmer) })
        }
        if settled && fixed == nil && standard == mended { return nil }
        let text = fixed.map {
            String(String.UnicodeScalarView(standard.unicodeScalars.dropLast($0.span.unicodeScalars.count))) + $0.correction
        } ?? standard
        guard let change = KhmerAutocorrect.change(from: run, to: text), !isKept(change.span),
              !(settled && KhmerAutocorrect.looksSame(change.span, change.correction)) else { return nil }
        return (change.span, change.correction)
    }

    /// The Khmer the composing roman word `word` silently auto-corrects to,
    /// or nil to leave it: a user-defined custom mapping (the user wrote it
    /// themselves; with no Khmer before it, only when it isn't a Latin word,
    /// mappingYieldsToLatin), or RomanRanker's top candidate when it's an exact
    /// spelling match that clearly beats every alternative
    /// (RomanRanker.isSafeAutoCommit). Fuzzy, prefix and model suggestions
    /// are never committed silently, and neither is a very common word of an
    /// enabled Latin language (mean), or a word supported by a known Latin
    /// phrase (the ban), unless the words before it are Khmer.
    /// The bar's lead Khmer candidate (correct), from the same ranking, but
    /// without waiting for the bar's Latin corrections: Space waits on this.
    func romanAutoCommit(word: String, prevOne: String, prevTwo: String,
                         isStartSentence: Bool, sentence: String? = nil) -> String? {
        let lower = word.lowercased(), roman = Self.romanKey(word)
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees, let dictionary else { return nil }
        let khmerContext = [prevOne, prevTwo].contains { $0.first.map(CorrectionRanker.isKhmer) ?? false }
        if let custom = trees.customRoman[roman] {
            // Not `ranked` below either: the mapping's word is in it too.
            if !khmerContext, mappingYieldsToLatin(word) { return nil }
            return TypingRules.customOverride(for: roman, picks: customPicks) ?? custom
        }
        if !khmerContext {
            let enabled = SharedStore.latinLanguages
            let words = [word, prevOne, prevTwo].map(TypingRules.latinWordKey)
            let phrase = "\(words[2]) \(words[0])"
            var latinCounts: [LatinLanguage: [Int32: [String: Int]]] = [:]
            for language in enabled {
                latinCounts[language] = [
                    1: dictionary.counts(for: words, gram: 1, lang: language.dbLang),
                    2: dictionary.counts(for: [phrase], gram: 2, lang: language.dbLang),
                ]
            }
            if TypingRules.preservesLatinWord(word, previous: [prevOne, prevTwo], enabled: enabled,
                                             count: { latinCounts[$2]?[$1]?[$0] ?? 0 },
                                             isRomanSpelling: mayBeRoman) {
                return nil
            }
        }
        let ranked = rankRoman(roman, trees: trees, dictionary: dictionary,
                               prevOne: prevOne, prevTwo: prevTwo,
                               isStartSentence: isStartSentence, sentence: sentence, limit: nil)
        guard let candidate = ranked.first?.word else { return nil }
        // A spelling only the user's picks give converts once picked twice,
        // even beside another word picked for it (one stray salar → សារ
        // mustn't hold back salar → សាលា), and never in a Latin sentence when
        // it's a Latin word (valise).
        if !trees.romanRanker.words(spelledBy: roman).contains(candidate),
           learnedPicks(of: candidate, for: roman) > 0 {
            guard learnedPicks(of: candidate, for: roman) >= 2 else { return nil }
            if !khmerContext, SharedStore.latinLanguages.contains(where: { count(of: lower, in: $0) > 0 }) {
                return nil
            }
            return candidate
        }
        if ranked.first?.match == .exact,
           (UserDefaults.standard.dictionary(forKey: Self.confirmedPicksKey) as? [String: Int])?["\(roman)|\(candidate)"] ?? 0 >= 2 {
            return candidate
        }
        return RomanRanker.isSafeAutoCommit(ranked) ? candidate : nil
    }

    /// Whether `word`, spelled as one of the user's custom mappings, reads as
    /// Latin when no Khmer comes before it: a very common word of an enabled
    /// language (to), or one missing its apostrophe or accent (Im → I'm),
    /// unless the user undid that fix. The mapping is then only offered in
    /// the bar. False for a word that isn't a custom mapping.
    func mappingYieldsToLatin(_ word: String) -> Bool {
        stateLock.lock()
        let isMapping = treeSet?.customRoman[Self.romanKey(word)] != nil
        stateLock.unlock()
        guard isMapping else { return false }
        return SharedStore.latinLanguages.contains { language in
            let count = self.count(of: word, in: language)
            if count >= TypingRules.commonEnglishCount { return true }
            let twin = LatinRanker.misspelledTwin(
                of: word,
                among: latinCorrections(word: word, language: language, prevOne: "<s>", prevTwo: "<s>",
                                        isStartSentence: false),
                count: { $0 == word ? count : shippedCount(of: $0, in: language) })
            return twin.map { !isRejected($0, of: word) } ?? false
        }
    }

    /// romanRun's probabilities after the text `left`, by the run's words
    /// before and the words judged: a run grows a word at a time, so each
    /// keystroke asks the model only about the last. Guarded by `runFitsLock`.
    private var runFits: (left: [String], fits: [[String]: [String: Double]]) = ([], [:])
    private let runFitsLock = NSLock()

    /// The Khmer that the roman words `romans`, left in Latin after the text
    /// `sentence`, spell together, a word each; nil unless one reading clearly
    /// leads (RomanRanker.readRun), or when they read as an enabled Latin
    /// language.
    /// ponytail: ranks without the user's own n-grams (PersonalNgrams.adapted);
    /// add them if runs keep missing words this user favours.
    func romanRun(_ romans: [String], after sentence: String) -> [String]? {
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees, let dictionary else { return nil }
        var options: [[String: Double]] = []
        for roman in romans.map(Self.romanKey) {
            if let custom = trees.customRoman[roman] {
                options.append([TypingRules.customOverride(for: roman, picks: customPicks) ?? custom: 1])
                continue
            }
            keptLock.lock()
            let learned = learnedSpellings[roman].map { Array($0.keys) } ?? []
            keptLock.unlock()
            let spellings = trees.romanRanker.spellings(of: roman, learned: learned)
            // Not a whole spelling (yet): done before the model is asked.
            guard !spellings.isEmpty else { return nil }
            options.append(spellings)
        }
        let latin = romans.map(TypingRules.latinWordKey), pairs = Array(zip(latin, latin.dropFirst()))
        for language in SharedStore.latinLanguages {
            // Not the user's own counts: words Space left in Latin are in them.
            let counts = [
                1: dictionary.counts(for: latin, gram: 1, lang: language.dbLang, includingLearned: false),
                2: dictionary.counts(for: pairs.map { "\($0) \($1)" }, gram: 2, lang: language.dbLang, includingLearned: false),
            ]
            if pairs.contains(where: { TypingRules.readsLatin($0, $1, count: { counts[Int($1)]?[$0] ?? 0 }) }) { return nil }
        }
        let left = khmerModelTokens(in: sentence, segmenter: trees.segmenter)
        runFitsLock.lock(); defer { runFitsLock.unlock() }
        if runFits.left != left || runFits.fits.count > 200 { runFits = (left, [:]) }
        return RomanRanker.readRun(options) { words, run in
            if SearchCancellation.isCancelled { return nil }
            let key = run + ["|"] + words.sorted()
            if let known = runFits.fits[key] { return known }
            let context = [RomanRanker.sentenceStart, RomanRanker.sentenceStart] + left + run
            let fit = trees.romanRanker.probabilities(
                of: words, prevOne: context[context.count - 2], prevTwo: context[context.count - 1],
                counts: { dictionary.counts(for: $0, gram: $1, lang: AkkharaDictionary.langKhmer) },
                fit: NeuralLM.khmer.map { model in { model.probabilities(of: $0, after: left + run) ?? [:] } })
            runFits.fits[key] = fit
            return fit
        }
    }

    private static let confirmedPicksKey = "confirmedRomanPicks"
    private static let customPicksKey = "customRomanPicks"

    private var customPicks: [String: [String: Int]] {
        get { UserDefaults.standard.dictionary(forKey: Self.customPicksKey) as? [String: [String: Int]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.customPicksKey) }
    }

    /// A roman word as the roman tables spell it: lowercase, without the
    /// apostrophes some write between syllables (k'nhom → knhom).
    static func romanKey(_ word: String) -> String {
        word.lowercased().filter { $0 != "'" && $0 != "’" }
    }

    /// Whether `word` could be roman Khmer rather than English: a spelling the
    /// dictionary, the spelling model or the user's mappings know. While the
    /// trees are still building, only the stored spellings and the user's
    /// mappings are checked (not the generated ones). Always no when roman
    /// suggestions are off.
    func mayBeRoman(_ word: String) -> Bool {
        guard SharedStore.romanCorrectionEnabled else { return false }
        let lower = Self.romanKey(word)
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees else {
            return SharedStore.customMappings.contains { $0.roman.lowercased() == lower }
                || dictionary?.hasRomanSpelling(lower) ?? true
        }
        keptLock.lock()
        let isLearned = learnedSpellings[lower] != nil
        keptLock.unlock()
        return trees.customRoman[lower] != nil || trees.romanRanker.isSpelling(lower) || isLearned
    }

    /// The enabled Latin language the words before the composing one are
    /// written in, or nil when they don't read as one (roman Khmer, no
    /// context). TypingRules.contextLanguage.
    func contextLanguage(prevOne: String, prevTwo: String,
                         enabled: [LatinLanguage] = SharedStore.latinLanguages,
                         preferring: LatinLanguage? = nil) -> LatinLanguage? {
        guard let dictionary, !enabled.isEmpty else { return nil }
        let words = [prevOne, prevTwo].map { $0.lowercased().replacingOccurrences(of: "’", with: "'") }
        var counts: [LatinLanguage: [String: Int]] = [:]
        for language in enabled {
            counts[language] = dictionary.counts(for: words, gram: 1, lang: language.dbLang)
        }
        return TypingRules.contextLanguage(previous: words, enabled: enabled,
                                           count: { counts[$1]?[$0] ?? 0 }, isRomanSpelling: mayBeRoman,
                                           preferring: preferring)
    }

    /// Remember that the user picked `khmer` for the roman spelling `roman`,
    /// as a pinyin keyboard remembers a pick: from then on it ranks as if
    /// the dictionary spelled it so, and Space converts it only once picked
    /// twice (romanAutoCommit). A spelling they had kept as typed is kept no
    /// longer. Only a pairing no stored spelling gives:
    /// a known one (reang → រាង) is left to context ranking, which the pick
    /// itself teaches (learnWord). Removed with the word from the app's
    /// learned words. Off when the user disables learning. Main thread only.
    func learn(roman: String, khmer: String) {
        let lower = Self.romanKey(roman)
        guard SharedStore.wordLearningEnabled,
              !lower.isEmpty, lower.allSatisfy({ $0.isASCII && $0.isLetter }) else { return }
        unkeep(roman)
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees else { return }
        // A custom spelling: another word picked twice in a row takes the lead.
        if let custom = trees.customRoman[lower] {
            TypingRules.countCustomPick(khmer, for: lower, custom: custom, picks: &customPicks)
            return
        }
        // A stored spelling (tov → ទៅ): count the pick; twice and Space converts it
        // even where the ranking is close (romanAutoCommit).
        if trees.romanRanker.words(spelledBy: lower).contains(khmer) {
            let key = "\(lower)|\(khmer)"
            var picks = UserDefaults.standard.dictionary(forKey: Self.confirmedPicksKey) as? [String: Int] ?? [:]
            picks[key, default: 0] += 1
            UserDefaults.standard.set(picks, forKey: Self.confirmedPicksKey)
            return
        }
        keptLock.lock()
        learnedSpellings[lower, default: [:]][khmer, default: 0] += 1
        let spellings = learnedSpellings
        keptLock.unlock()
        saveSpellings(spellings)
    }

    /// The user typed the Khmer for `roman` themselves because the bar had
    /// none: save it as the newest custom mapping for that spelling, so it's
    /// offered first and Space converts it from now on (a Latin word only
    /// after Khmer, mappingYieldsToLatin).
    /// Unlike `learn`, a spelling the dictionary knows is taught too: the user
    /// chose this word. Main thread only.
    func teach(roman: String, khmer: String) {
        let lower = Self.romanKey(roman)
        // A zero-width space typed while teaching would be inserted with the word.
        let khmer = khmer.replacingOccurrences(of: "\u{200B}", with: "")
        guard !lower.isEmpty, lower.allSatisfy({ $0.isASCII && $0.isLetter }),
              khmer.unicodeScalars.contains(where: { (0x1780...0x17FF).contains($0.value) }) else { return }
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        let mapping = CustomMapping(khmer: khmer, roman: lower)
        var mappings = SharedStore.customMappings
        // The newest mapping for a spelling wins when the trees are rebuilt.
        mappings.removeAll { $0 == mapping }
        SharedStore.customMappings = mappings + [mapping]
        customPicks[lower] = nil
        if let trees { offerNow(roman: lower, khmer: khmer, in: trees) }
    }

    /// Take a new custom mapping into effect now; the next full rebuild (on
    /// the version bump) also adds it to the fuzzy tree.
    private func offerNow(roman lower: String, khmer: String, in trees: TreeSet) {
        var customRoman = trees.customRoman
        customRoman[lower] = khmer
        let updated = TreeSet(khmer: trees.khmer, roman: trees.roman,
                              romanRanker: trees.romanRanker, segmenter: trees.segmenter,
                              customRoman: customRoman,
                              foldedKhmer: trees.foldedKhmer, slips: trees.slips)
        stateLock.lock()
        treeSet = updated
        stateLock.unlock()
    }

    /// Roman→Khmer candidates offered per keystroke; the bar shows the best and
    /// the expandable list the rest.
    private static let romanLimit = 20

    /// Edit-distance tolerance for fuzzy matching `word`. Scalar count, not
    /// Character count: Khmer graphemes cluster several scalars, which would
    /// understate length (and thus tolerance) badly. Capped at 3: tolerance 4
    /// visits most of the tree (~2× the search cost) while returning almost
    /// nothing that survives ranking.
    private static func tolerance(for word: String) -> Int {
        switch word.unicodeScalars.count {
        case ...2: return 1
        case ...4: return 2
        default:   return 3
        }
    }

    /// The bar's tolerance for Latin letters (roman Khmer, English, French):
    /// two typos at most. A third made a word of five letters or more
    /// search ~3× longer (a debug build's Latin corrections: 510 → 170 ms at
    /// five letters, 960 → 310 at eight) while ranking roman typos worse
    /// (86.7% → 86.1% first, compare_ranker.py --text) and adding Latin picks that
    /// auto-correction, capped at two up to eight letters, never makes.
    private static func latinTolerance(for word: String) -> Int {
        min(tolerance(for: word), 2)
    }

    /// RomanRanker's candidates for the lowercased roman input `lower`, with
    /// the context words mapped to the n-gram tables' tokens ("<s>" at a
    /// sentence start, "<oth>"/"<num>" for non-Khmer words), and with the
    /// Khmer model judging them by `sentence`, the text before `lower`.
    private func rankRoman(_ lower: String, trees: TreeSet, dictionary: AkkharaDictionary,
                           prevOne: String, prevTwo: String, isStartSentence: Bool, sentence: String? = nil,
                           limit: Int? = AkkharaCorrector.romanLimit) -> [RomanRanker.Candidate] {
        let lang = AkkharaDictionary.langKhmer
        let one: String, two: String
        if isStartSentence || prevTwo.isEmpty {
            (one, two) = (RomanRanker.sentenceStart, RomanRanker.sentenceStart)
        } else {
            two = CorrectionRanker.tokenize(prevTwo, lang: lang)
            one = prevOne.isEmpty ? RomanRanker.sentenceStart : CorrectionRanker.tokenize(prevOne, lang: lang)
        }
        keptLock.lock()
        let learned = learnedSpellings[lower].map { Array($0.keys).sorted() } ?? []
        keptLock.unlock()
        let cache = trees.lastRoman
        let key = RomanRankingCache.Key(roman: lower, prevOne: one, prevTwo: two,
                                        sentence: isStartSentence ? "" : sentence,
                                        learned: learned, personalVersion: personal.version)
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if cache.key == key { return RomanRanker.limited(cache.ranked, to: limit) }
        let fuzzy = typingSignposter.withIntervalSignpost("Roman tree search") {
            trees.roman.search(Array(lower.unicodeScalars), tolerance: Self.latinTolerance(for: lower))
                .map { (roman: $0.word, distance: $0.distance) }
        }
        // A search cut short by the next keystroke found nothing: not cached.
        if SearchCancellation.isCancelled { return [] }
        // The model's fit, mixed with how the user writes (PersonalNgrams.adapted).
        let fit = sentence.flatMap { sentence in
            NeuralLM.khmer.map { model in
                let left = isStartSentence ? [] : khmerModelTokens(in: sentence, segmenter: trees.segmenter)
                return { [personal] words in
                    let fit = model.probabilities(of: words, after: left) ?? [:]
                    return typingSignposter.withIntervalSignpost("Personal adapt") {
                        personal.adapted(Dictionary(words.map { ($0, fit[$0] ?? 0) }) { first, _ in first },
                                         prevTwo: two)
                    }
                }
            }
        }
        let ranked = typingSignposter.withIntervalSignpost("Roman ranking") {
            trees.romanRanker.rank(lower, fuzzy: fuzzy, learned: learned, prevOne: one, prevTwo: two,
                                   counts: { dictionary.counts(for: $0, gram: $1, lang: lang) },
                                   fit: fit, limit: nil)
        }
        (cache.key, cache.ranked) = (key, ranked)
        return RomanRanker.limited(ranked, to: limit)
    }

    /// The Khmer model's tokens for `sentence`, as tools/khmer_lm/prep.py
    /// cuts its training text: Khmer runs split into dictionary words
    /// (known misspellings as their standard form), "<unk>" for a chunk no
    /// word covers, "<num>" for a number and "<oth>" for anything else.
    /// Nil until the trees are built.
    func khmerModelTokens(in sentence: String) -> [String]? {
        guard let segmenter else { return nil }
        return khmerModelTokens(in: sentence, segmenter: segmenter)
    }

    private func khmerModelTokens(in sentence: String, segmenter: KhmerSegmenter, whole: Bool = false) -> [String] {
        tokensLock.lock()
        defer { tokensLock.unlock() }
        if !whole, let cached = lastTokens, cached.sentence == sentence { return cached.tokens }
        let signpost = typingSignposter.beginInterval("Khmer tokens")
        defer { typingSignposter.endInterval("Khmer tokens", signpost) }
        var tokens: [String] = []
        for piece in KhmerAutocorrect.normalize(sentence).split(whereSeparator: TypingEngine.isBoundary) {
            var run = "", runIsKhmer = false
            func flush() {
                guard !run.isEmpty else { return }
                if runIsKhmer {
                    tokens += segmenter.dictionarySegments(of: run, whole: whole).map {
                        $0.isUnknown ? "<unk>" : KhmerAutocorrect.knownMisspellings[$0.text] ?? $0.text
                    }
                } else {
                    tokens.append(run.allSatisfy(\.isNumber) ? "<num>" : "<oth>")
                }
                run = ""
            }
            for character in piece {
                let isKhmer = character.unicodeScalars.first.map {
                    (0x1780...0x17D3).contains($0.value) || [0x17D7, 0x17DC, 0x17DD].contains($0.value)
                } ?? false
                if isKhmer != runIsKhmer { flush(); runIsKhmer = isKhmer }
                run.append(character)
            }
            flush()
        }
        if !whole { lastTokens = (sentence, tokens) }
        return tokens
    }

    /// Interleave two candidate lists as 2-from-a, 2-from-b, repeating.
    private func interleave(_ a: [String], _ b: [String]) -> [String] {
        var output: [String] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count { output.append(a[i]); i += 1 }
            if i < a.count { output.append(a[i]); i += 1 }
            if j < b.count { output.append(b[j]); j += 1 }
            if j < b.count { output.append(b[j]); j += 1 }
        }
        return output
    }

}
