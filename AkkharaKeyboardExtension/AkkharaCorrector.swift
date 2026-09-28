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

import Foundation

final class AkkharaCorrector {

    /// Shared instance so the BK-trees are built once per extension process,
    /// not once per keyboard presentation.
    static let shared = AkkharaCorrector()

    let dictionary = AkkharaDictionary()

    /// The user's learned Khmer counts, blended into every dictionary query.
    /// Kept in the extension's own container: without Full Access the
    /// keyboard can't count on writing to the App Group.
    let personal: PersonalNgrams
    private var unsavedLearns = 0
    /// Words the user kept over an auto-correction, by lowercased form.
    /// Guarded by `keptLock`: kept on the main thread, read from the
    /// suggestion queue.
    private var keptWords: [String: String]
    private let keptLock = NSLock()
    private let saveQueue = DispatchQueue(label: "akkhara.learned-words.save", qos: .utility)

    /// Everything a correction pass reads, bundled so it can be swapped in
    /// atomically. Immutable once built.
    private struct TreeSet {
        let khmer: BKTree
        let english: BKTree
        let roman: BKTree
        let romanRanker: RomanRanker
        let segmenter: KhmerSegmenter
        let specialCases: [String: String]
        /// User-defined roman→Khmer mappings, always offered first: the
        /// user wrote them, so they outrank anything the dictionary scores.
        let customRoman: [String: String]
        /// Every Khmer word, folded (KhmerAutocorrect.fold), so a correct
        /// spelling variant is never auto-corrected.
        let foldedKhmer: Set<String>
    }

    /// Guards `treeSet`: `correct`/`segmenter` run on the keyboard's suggestion
    /// queue while finished builds are swapped in from the main thread.
    private let stateLock = NSLock()
    private var treeSet: TreeSet?
    /// The English tree and its special cases, published as soon as they are
    /// built (a fraction of the whole build), so English auto-correction works
    /// from the first word after a launch. Guarded by `stateLock`.
    private var english: (tree: BKTree, specialCases: [String: String])?

    /// Splits spaceless Khmer runs into words; built with the trees, nil until then.
    var segmenter: KhmerSegmenter? {
        stateLock.lock(); defer { stateLock.unlock() }
        return treeSet?.segmenter
    }

    private var ready = false
    private var building = false
    /// SharedStore.customMappingsVersion the current trees were built with.
    private var builtMappingsVersion = -1
    private var readyObservers: [() -> Void] = []

    var isReady: Bool { ready }

    /// Rebuild the trees when the user edited the custom dictionary in the
    /// container app since they were built. The old trees keep serving until
    /// the replacements are swapped in. Called whenever the keyboard appears.
    func refreshCustomMappingsIfNeeded() {
        guard ready, !building,
              builtMappingsVersion != SharedStore.customMappingsVersion else { return }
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
        keptWords = Self.loadKept()
        dictionary?.personal = personal
        buildTreesInBackground()
    }

    // MARK: - Learning

    private static var personalURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("learned-words.json")
    }

    private static func loadPersonal() -> PersonalNgrams {
        guard let url = personalURL, let data = try? Data(contentsOf: url),
              let store = PersonalNgrams(data: data) else { return PersonalNgrams() }
        return store
    }

    /// Count one use of the Khmer `word` after `prevOne prevTwo`, unless the
    /// user turned learning off. Saved every 10 uses and when the keyboard
    /// goes away. Main thread only.
    func learnWord(_ word: String, prevOne: String, prevTwo: String) {
        guard SharedStore.wordLearningEnabled else { return }
        personal.learn(word, prevOne: prevOne, prevTwo: prevTwo)
        unsavedLearns += 1
        if unsavedLearns >= 10 { savePersonal() }
    }

    /// Write learned counts to disk if anything changed. Main thread only.
    func savePersonal() {
        guard unsavedLearns > 0, let url = Self.personalURL, let data = personal.data() else { return }
        unsavedLearns = 0
        saveQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Forget everything learned when the container app's "Forget learned
    /// words" bumped the reset counter since the keyboard last looked.
    func resetPersonalIfRequested() {
        let requested = SharedStore.learnedWordsResetCount
        let appliedKey = "learnedWordsResetCount"
        guard UserDefaults.standard.integer(forKey: appliedKey) != requested else { return }
        UserDefaults.standard.set(requested, forKey: appliedKey)
        personal.removeAll()
        unsavedLearns = 1
        savePersonal()
        keptLock.lock()
        keptWords = [:]
        keptLock.unlock()
        saveKept([])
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
    /// auto-corrected again and is offered as they type it. Off when the
    /// user disables learning. Main thread only.
    func keep(_ word: String) {
        guard SharedStore.wordLearningEnabled, !word.isEmpty else { return }
        keptLock.lock()
        let isNew = keptWords[word.lowercased()] != word
        keptWords[word.lowercased()] = word
        let words = Array(keptWords.values)
        keptLock.unlock()
        if isNew { saveKept(words) }
    }

    /// Whether the user kept `word` (in any capitalisation) over an
    /// auto-correction.
    func isKept(_ word: String) -> Bool {
        keptLock.lock(); defer { keptLock.unlock() }
        return keptWords[word.lowercased()] != nil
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
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            // English first, and usable at once: auto-correction needs only it.
            let english = BKTree()
            var special: [String: String] = [:]
            dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, other, _ in
                english.add(word, other: "")
                if !other.isEmpty { special[word] = other }
            }
            self.stateLock.lock()
            self.english = (english, special)
            self.stateLock.unlock()
            // Khmer words feed the Khmer tree; their romanisations (the `other`
            // column) feed the roman→Khmer tree, mapping each romanisation back
            // to its Khmer word.
            let khmer = BKTree()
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
            // User-defined mappings from the container app (Android's
            // SpellCorrector.addKhmerWord): joins both trees and the segmenter.
            var customRoman: [String: String] = [:]
            for mapping in SharedStore.customMappings {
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
            if let url = Bundle.main.url(forResource: "RomanSpellings", withExtension: "tsv"),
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
                                          counts: khmerCounts)
            let foldedKhmer = Set(khmerCounts.keys.map(KhmerAutocorrect.fold))
            let segmenter = KhmerSegmenter(counts: khmerCounts,
                                           maxWordScalars: maxWordScalars,
                                           ml: MLWordSegmenter())
            DispatchQueue.main.async {
                let set = TreeSet(khmer: khmer, english: english, roman: roman,
                                  romanRanker: romanRanker,
                                  segmenter: segmenter, specialCases: special,
                                  customRoman: customRoman, foldedKhmer: foldedKhmer)
                self.stateLock.lock()
                self.treeSet = set
                self.stateLock.unlock()
                self.builtMappingsVersion = mappingsVersion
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
    func correct(word: String, language: KeyboardLanguage,
                 prevOne: String, prevTwo: String, isStartSentence: Bool,
                 isCancelled: () -> Bool = { false }) -> [String] {
        guard !word.isEmpty, let dictionary else { return [] }
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees else {
            if let first = word.first, !isKhmer(first), SharedStore.romanCorrectionEnabled {
                return dictionary.romanCompletions(prefix: word.lowercased(), limit: 6)
            }
            return []
        }

        let tolerance = Self.tolerance(for: word)

        if isKhmer(word.first!) {
            return correctBy(dictionary: dictionary, tree: trees.khmer,
                             misspelling: KhmerAutocorrect.normalize(word), lang: AkkharaDictionary.langKhmer,
                             tolerance: tolerance, prevOne: prevOne, prevTwo: prevTwo,
                             isStartSentence: isStartSentence, specialCases: trees.specialCases)
        } else {
            // Latin input: interleave roman→Khmer transliterations with
            // English corrections, 2 roman then 2 English — matching the
            // Android SpellCorrector. Each source is gated by its user toggle
            // (Android's KEY_RM_CORRECTION_MODE / KEY_EN_CORRECTION_MODE).
            //
            // Roman→Khmer: the user's custom mapping, then RomanRanker's
            // dictionary ranking.
            let lower = word.lowercased()
            var romanOut: [String] = []
            if SharedStore.romanCorrectionEnabled {
                if let custom = trees.customRoman[lower] { romanOut.append(custom) }
                for candidate in rankRoman(lower, trees: trees, dictionary: dictionary,
                                           prevOne: prevOne, prevTwo: prevTwo,
                                           isStartSentence: isStartSentence)
                where !romanOut.contains(candidate.word) {
                    romanOut.append(candidate.word)
                }
            }
            if isCancelled() { return [] }
            let englishOut = SharedStore.englishCorrectionEnabled
                ? correctEnglish(dictionary: dictionary, tree: trees.english, misspelling: lower,
                                 tolerance: tolerance, prevOne: prevOne, prevTwo: prevTwo,
                                 isStartSentence: isStartSentence, specialCases: trees.specialCases)
                : []
            // English leads once the sentence is being kept in Latin.
            return TypingRules.isLatinContext(previous: [prevOne, prevTwo])
                ? interleave(englishOut, romanOut) : interleave(romanOut, englishOut)
        }
    }

    /// English corrections of the Latin `word`, best first by the preceding
    /// words — the pool English auto-correction picks from. At most two
    /// typos away (one for a word of four letters or fewer), so a silent
    /// correction never strays far from what was typed.
    func englishCorrections(word: String, prevOne: String, prevTwo: String,
                            isStartSentence: Bool) -> [String] {
        guard let dictionary else { return [] }
        stateLock.lock()
        let english = english
        stateLock.unlock()
        guard let english else { return [] }
        return correctEnglish(dictionary: dictionary, tree: english.tree, misspelling: word.lowercased(),
                              tolerance: min(Self.tolerance(for: word), 2),
                              maxTypos: word.unicodeScalars.count <= 4 ? 1 : 2,
                              prevOne: prevOne, prevTwo: prevTwo,
                              isStartSentence: isStartSentence, specialCases: english.specialCases)
    }

    /// The auto-correction for the end of the spaceless Khmer run `run`, as
    /// (typed span, correction), or nil to leave it as typed. `prevOne` and
    /// `prevTwo` are the words before the run. Nil until the trees are built.
    func khmerAutocorrection(run: String, prevOne: String, prevTwo: String) -> (word: String, correction: String)? {
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees, let dictionary else { return nil }
        let analysis = KhmerAutocorrect.analyze(
            run: run, segments: trees.segmenter.dictionarySegments(of: run),
            prevOne: prevOne, prevTwo: prevTwo,
            maxWordScalars: trees.segmenter.maxWordScalars,
            isVariantOfKnown: { trees.foldedKhmer.contains($0) },
            search: { query in
                trees.khmer.search(Array(query.unicodeScalars), tolerance: KhmerAutocorrect.searchTolerance)
                    .map { ($0.word, $0.distance) }
            },
            ngramCounts: { dictionary.counts(for: $0, gram: $1, lang: AkkharaDictionary.langKhmer) })
        return KhmerAutocorrect.decide(analysis).map { ($0.span, $0.correction) }
    }

    /// Whether `candidate` is safe to silently auto-correct the composing
    /// roman word `word` to: true for a user-defined custom mapping (the user
    /// wrote it themselves), or RomanRanker's top candidate when it's an
    /// exact spelling match that clearly beats every alternative
    /// (RomanRanker.isSafeAutoCommit). Fuzzy, prefix and model suggestions
    /// are never committed silently, and neither is a very common English
    /// word (ban, mean) unless the words before it are Khmer.
    func isSafeToAutoCommit(candidate: String, word: String, prevOne: String, prevTwo: String,
                            isStartSentence: Bool) -> Bool {
        let lower = word.lowercased()
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees, let dictionary else { return false }
        if let custom = trees.customRoman[lower] { return custom == candidate }
        let khmerContext = [prevOne, prevTwo].contains { $0.first.map(isKhmer) ?? false }
        if !khmerContext,
           (dictionary.counts(for: [lower], gram: 1, lang: AkkharaDictionary.langEnglish)[lower] ?? 0)
            >= TypingRules.commonEnglishCount {
            return false
        }
        let ranked = rankRoman(lower, trees: trees, dictionary: dictionary,
                               prevOne: prevOne, prevTwo: prevTwo,
                               isStartSentence: isStartSentence, limit: nil)
        return ranked.first?.word == candidate && RomanRanker.isSafeAutoCommit(ranked)
    }

    /// Whether `word` could be roman Khmer rather than English: a spelling the
    /// dictionary, the spelling model or the user's mappings know. While the
    /// trees are still building, only the stored spellings and the user's
    /// mappings are checked (not the generated ones). Always no when roman
    /// suggestions are off.
    func mayBeRoman(_ word: String) -> Bool {
        guard SharedStore.romanCorrectionEnabled else { return false }
        let lower = word.lowercased()
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees else {
            return SharedStore.customMappings.contains { $0.roman.lowercased() == lower }
                || dictionary?.hasRomanSpelling(lower) ?? true
        }
        return trees.customRoman[lower] != nil || trees.romanRanker.isSpelling(lower)
    }

    /// Whether the words before the composing one read as English, so the
    /// Latin layout favours English over roman→Khmer (TypingRules.isEnglishContext).
    func isEnglishContext(prevOne: String, prevTwo: String) -> Bool {
        guard let dictionary else { return false }
        let words = [prevOne, prevTwo].map { $0.lowercased() }
        let counts = dictionary.counts(for: words, gram: 1, lang: AkkharaDictionary.langEnglish)
        return TypingRules.isEnglishContext(previous: words, englishCount: { counts[$0] ?? 0 },
                                            isRomanSpelling: mayBeRoman)
    }

    /// Remember that the user picked `khmer` for the roman spelling `roman`,
    /// so it's offered first and Space converts it from now on. Only spellings
    /// the dictionary doesn't know are learned: a known one (e.g. "neak" →
    /// អ្នក / នាក់) is ambiguous by design and left to context ranking.
    /// Saved as a custom mapping, so the user can review or delete it in the
    /// container app. Off when the user disables learning. Main thread only.
    func learn(roman: String, khmer: String) {
        let lower = roman.lowercased()
        guard SharedStore.wordLearningEnabled,
              !lower.isEmpty, lower.allSatisfy({ $0.isASCII && $0.isLetter }) else { return }
        stateLock.lock()
        let trees = treeSet
        stateLock.unlock()
        guard let trees, trees.customRoman[lower] == nil,
              trees.romanRanker.words(spelledBy: lower).isEmpty else { return }
        SharedStore.customMappings.append(CustomMapping(khmer: khmer, roman: lower))
        // Take effect now; the next full rebuild (on the version bump) also
        // adds it to the fuzzy tree.
        var customRoman = trees.customRoman
        customRoman[lower] = khmer
        let updated = TreeSet(khmer: trees.khmer, english: trees.english, roman: trees.roman,
                              romanRanker: trees.romanRanker, segmenter: trees.segmenter,
                              specialCases: trees.specialCases, customRoman: customRoman,
                              foldedKhmer: trees.foldedKhmer)
        stateLock.lock()
        treeSet = updated
        stateLock.unlock()
    }

    /// Roman→Khmer candidates shown per keystroke.
    private static let romanLimit = 6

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

    /// RomanRanker's candidates for the lowercased roman input `lower`, with
    /// the context words mapped to the n-gram tables' tokens ("<s>" at a
    /// sentence start, "<oth>"/"<num>" for non-Khmer words).
    private func rankRoman(_ lower: String, trees: TreeSet, dictionary: AkkharaDictionary,
                           prevOne: String, prevTwo: String, isStartSentence: Bool,
                           limit: Int? = AkkharaCorrector.romanLimit) -> [RomanRanker.Candidate] {
        let lang = AkkharaDictionary.langKhmer
        let one: String, two: String
        if isStartSentence || prevTwo.isEmpty {
            (one, two) = (RomanRanker.sentenceStart, RomanRanker.sentenceStart)
        } else {
            two = tokenize(prevTwo, lang: lang)
            one = prevOne.isEmpty ? RomanRanker.sentenceStart : tokenize(prevOne, lang: lang)
        }
        let fuzzy = trees.roman.search(Array(lower.unicodeScalars),
                                       tolerance: Self.tolerance(for: lower))
            .map { (roman: $0.word, distance: $0.distance) }
        return trees.romanRanker.rank(lower, fuzzy: fuzzy, prevOne: one, prevTwo: two,
                                      counts: { dictionary.counts(for: $0, gram: $1, lang: lang) },
                                      limit: limit)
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

    /// English words near the lowercased `misspelling` (within the tree's
    /// `tolerance`, and at most `maxTypos` typos when given), best first by
    /// EnglishRanker, in the dictionary's capitalisation or capitalised at a
    /// sentence start.
    private func correctEnglish(dictionary: AkkharaDictionary, tree: BKTree, misspelling: String,
                                tolerance: Int, maxTypos: Int? = nil,
                                prevOne: String, prevTwo: String, isStartSentence: Bool,
                                specialCases: [String: String]) -> [String] {
        let lang = AkkharaDictionary.langEnglish
        // The English tables are lowercase ("i am", not "I am").
        let one = tokenize(prevOne, lang: lang).lowercased()
        let two = tokenize(prevTwo, lang: lang).lowercased()
        let words = Array(Set(tree.search(Array(misspelling.unicodeScalars), tolerance: tolerance)
            .map { $0.word.lowercased() }))
        guard !words.isEmpty else { return [] }
        let counts = dictionary.counts(for: EnglishRanker.keys(for: words, prevOne: one, prevTwo: two),
                                       lang: lang)
        var seen = Set<String>()
        var output: [String] = []
        for candidate in EnglishRanker.rank(misspelling, words: words, prevOne: one, prevTwo: two,
                                            counts: counts)
        where maxTypos.map({ candidate.typos <= $0 }) ?? true {
            var keyword = candidate.word
            if let special = specialCases[keyword], !special.isEmpty {
                keyword = special
            } else if isStartSentence {
                keyword = keyword.prefix(1).uppercased() + keyword.dropFirst()
            }
            if seen.insert(keyword.lowercased()).inserted { output.append(keyword) }
            if output.count >= 10 { break }
        }
        return output
    }

    private func correctBy(dictionary: AkkharaDictionary, tree: BKTree,
                           misspelling: String, lang: Int32, tolerance: Int,
                           prevOne: String, prevTwo: String, isStartSentence: Bool,
                           specialCases: [String: String]) -> [String] {
        let tokenOne = tokenize(prevOne, lang: lang)
        let tokenTwo = tokenize(prevTwo, lang: lang)

        // Gather fuzzy candidates and every context key we need counts for.
        var candidates: [(word: String, distance: Int)] = []
        var keys: Set<String> = ["<s>", "<s> <s>", "<s> <s> <s>"]
        for result in tree.search(Array(misspelling.unicodeScalars), tolerance: tolerance) {
            let word = result.word.lowercased()
            candidates.append((word, result.distance))
            keys.insert(word)
            keys.insert("\(tokenTwo) \(word)")
            keys.insert("\(tokenOne) \(tokenTwo) \(word)")
        }
        guard !candidates.isEmpty else { return [] }

        let counts = dictionary.counts(for: Array(keys), lang: lang)
        let triContext = counts["<s> <s> <s>"] ?? 0
        let biContext = counts["<s> <s>"] ?? 0
        let uniContext = counts["<s>"] ?? 0

        var scored: [(keyword: String, score: Double)] = []
        for candidate in candidates {
            let word = candidate.word
            let distance = candidate.distance
            let weight: Double = distance < 1 ? 1.0 : (distance <= 2 ? 0.95 : (distance <= 3 ? 0.6 : 0.5))

            var score = 0.0
            if distance == 0 {
                score = 1.0
            } else if let c = counts["\(tokenOne) \(tokenTwo) \(word)"], triContext > 0 {
                score = weight * Double(c) / Double(triContext)
            } else if let c = counts["\(tokenTwo) \(word)"], biContext > 0 {
                score = 0.4 * weight * Double(c) / Double(biContext)
            } else if let c = counts[word], uniContext > 0 {
                score = 0.4 * 0.4 * weight * Double(c) / Double(uniContext)
            }

            var keyword = word
            if let special = specialCases[word], !special.isEmpty {
                keyword = special
            } else if lang == AkkharaDictionary.langEnglish && isStartSentence {
                keyword = word.prefix(1).uppercased() + word.dropFirst()
            }
            scored.append((keyword, score))
        }

        scored.sort { $0.score > $1.score }

        var seen = Set<String>()
        var output: [String] = []
        for item in scored where seen.insert(item.keyword.lowercased()).inserted {
            output.append(item.keyword)
            if output.count >= 10 { break }
        }
        return output
    }

    // MARK: - Helpers

    /// Matches the Android sentence-context tokens used to build n-gram keys.
    private func tokenize(_ word: String, lang: Int32) -> String {
        if word.isEmpty { return "<oth>" }
        if word == "<s>" || word == "<s> <s>" { return word }
        guard let first = word.first else { return "<oth>" }
        if first.isNumber || ("០"..."៩").contains(first) { return "<num>" }
        if isKhmer(first) && lang == AkkharaDictionary.langKhmer { return word }
        if ("a"..."z").contains(first) || ("A"..."Z").contains(first),
           lang == AkkharaDictionary.langEnglish { return word }
        return "<oth>"
    }

    /// First Khmer consonant/independent-vowel range (ក…ឳ), as in the Android check.
    private func isKhmer(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return (0x1780...0x17B3).contains(scalar.value)
    }

}
