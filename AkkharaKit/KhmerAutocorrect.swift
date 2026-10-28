//
//  KhmerAutocorrect.swift
//  AkkharaKit
//
//  Khmer auto-correction: which spans of a spaceless Khmer run to replace
//  when space is pressed -- or, as you type, once the word after a typo is
//  whole (`correctRun` settled) -- and whether each correction is sure
//  enough to apply without asking. Khmer runs on without spaces, so the last few
//  words of the run are checked, not just the last one. Precision first.
//  First the run is mended: marks typed in an order that's never correct
//  Khmer (ប្រឆំាង, សមេ្តច) are put right where that makes a word. Then a word
//  is left alone unless the dictionary can't read it and it is one edit
//  (a neighbouring key or a look-alike) from a clearly most-likely word.
//
//  ml/roman2khmer/comparison/compare_khmer_autocorrect.py mirrors this
//  step for step and holds it to the ship gate; its results tables have
//  the numbers, on held-out text and on real typos mined from it
//  (tools/khmer_ngrams/mine_typos.py). Change both files together and
//  re-run the script.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

enum KhmerAutocorrect {

    /// A piece of the dictionary segmentation (KhmerSegmenter.dictionarySegments).
    struct Segment: Equatable {
        let text: String
        let isUnknown: Bool
    }

    struct Candidate {
        /// The typed text the correction replaces (a suffix of the run).
        let span: String
        let word: String
        let distance: Int
        let count: Int
        let contextProbability: Double
    }

    struct Analysis {
        /// The tail isn't a sequence of well-formed syllables, so it can't be
        /// a correct word the dictionary lacks.
        let isIllFormed: Bool
        let candidates: [Candidate]
    }

    /// Tuned by `compare_khmer_autocorrect.py --tune`, then made stricter
    /// for headroom (see the results table in that script).
    struct Thresholds {
        var minScalars = 2
        var minCount = 50
        var margin = 20.0
        /// Two-edit corrections of well-formed text need a span this long
        /// (off: long unknown words are exactly the ones two edits from
        /// something).
        var twoEditMinScalars = 99
        var editPenalty = 0.1
        var illFormedMargin = 10.0
        /// Both margins are this many times stricter for a word inside the
        /// run, where its end is a guess.
        var midScale = 3.0
        /// With learned slips (SlipModel), well-formed text is corrected only
        /// to a word this few ordinary slips away: log(channel) / log(editPenalty).
        var slipGate = 1.75

        static let shipped = Thresholds()
    }

    /// One edit turning the intended word into what was typed: a scalar
    /// for another (វ → រ), one left out (typed ""), one added (intended ""),
    /// or two swapped (ម៌ → ៌ម).
    struct Slip: Hashable {
        let intended: String
        let typed: String
    }

    /// How often each slip happens in real Khmer typing (KhmerSlips.tsv,
    /// tools/khmer_ngrams/learn_slips.py), so a common slip (្ធ typed ្ឋ, ី
    /// typed ិ) costs less than an ordinary one and a correction two common
    /// slips away can pass.
    struct SlipModel {
        /// How much likelier than an ordinary slip each learned one is.
        let factors: [Slip: Double]
        /// The keyboard distance for slips not learned (BKTree's).
        let table: Levenshtein.Table

        /// From KhmerSlips.tsv: intended<TAB>typed<TAB>factor per line.
        init(tsv: String, table: Levenshtein.Table) {
            var factors: [Slip: Double] = [:]
            for line in tsv.split(separator: "\n", omittingEmptySubsequences: true) {
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard fields.count == 3, let factor = Double(fields[2]) else { continue }
                factors[Slip(intended: String(fields[0]), typed: String(fields[1]))] = factor
            }
            self.factors = factors
            self.table = table
        }

        /// How likely `word` was typed as `span`, relative to an exact match:
        /// a learned slip weighs editPenalty x its factor, any other
        /// editPenalty per keyboard edit, as without the model. Two slips or
        /// more count only when each is learned and at most one adds or
        /// drops a scalar (two is mostly a word cut in the wrong place:
        /// ារម្មណ៍ fixed as ាអារម្មណ៍); otherwise editPenalty^3.
        func channel(span: String, word: String, editPenalty p: Double) -> Double {
            let edits = KhmerAutocorrect.slips(typed: Array(normalize(span).unicodeScalars),
                                               intended: Array(word.unicodeScalars))
            var weight = 1.0
            for slip in edits {
                if let factor = factors[slip] {
                    weight *= min(max(p * factor, p * p), 0.9)
                } else {
                    let cost = slip.intended.unicodeScalars.count == 2 ? 2
                        : Levenshtein.distance(Array(slip.intended.unicodeScalars), Array(slip.typed.unicodeScalars),
                                               table: table)
                    weight *= pow(p, Double(cost))
                }
            }
            let indels = edits.filter { $0.intended.unicodeScalars.count != $0.typed.unicodeScalars.count }.count
            if edits.count > 1 && (edits.contains { factors[$0] == nil } || indels > 1) {
                weight = min(weight, p * p * p)
            }
            return weight
        }
    }

    /// The slips turning `intended` into `typed` (Damerau-Levenshtein on
    /// scalars), in order.
    static func slips(typed: [Unicode.Scalar], intended: [Unicode.Scalar]) -> [Slip] {
        let n = intended.count, m = typed.count
        var d = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { d[i][0] = i }
        for j in 0...m { d[0][j] = j }
        func swapped(_ i: Int, _ j: Int) -> Bool {
            i > 1 && j > 1 && intended[i - 1] == typed[j - 2] && intended[i - 2] == typed[j - 1]
        }
        if n > 0 && m > 0 {
            for i in 1...n {
                for j in 1...m {
                    d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1,
                                  d[i - 1][j - 1] + (intended[i - 1] == typed[j - 1] ? 0 : 1))
                    if swapped(i, j) && intended[i - 1] != typed[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
                }
            }
        }
        func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String { String(String.UnicodeScalarView(scalars)) }
        var out: [Slip] = []
        var i = n, j = m
        while i > 0 || j > 0 {
            if i > 0 && j > 0 && intended[i - 1] == typed[j - 1] && d[i][j] == d[i - 1][j - 1] {
                i -= 1; j -= 1
            } else if swapped(i, j) && d[i][j] == d[i - 2][j - 2] + 1 {
                out.append(Slip(intended: string(intended[(i - 2)..<i]), typed: string(typed[(j - 2)..<j])))
                i -= 2; j -= 2
            } else if i > 0 && j > 0 && d[i][j] == d[i - 1][j - 1] + 1 {
                out.append(Slip(intended: string(intended[(i - 1)..<i]), typed: string(typed[(j - 1)..<j])))
                i -= 1; j -= 1
            } else if i > 0 && d[i][j] == d[i - 1][j] + 1 {
                out.append(Slip(intended: string(intended[(i - 1)..<i]), typed: ""))
                i -= 1
            } else {
                out.append(Slip(intended: "", typed: string(typed[(j - 1)..<j])))
                j -= 1
            }
        }
        return out.reversed()
    }

    /// A span joins at most this many trailing segments...
    static let maxMerged = 3
    /// ...and one of the last `unknownWithin` must be unknown. A typo inside
    /// a word often leaves a known fragment after the unknown chunk
    /// (ម|នា for មាន).
    static let unknownWithin = 2
    static let searchTolerance = 2
    /// Only typos in the last few segments, still in view, are fixed: one
    /// further back would change silently, and in the gate fixes nothing more.
    static let maxReach = 3

    // MARK: - Text rules

    private static let coeng: Unicode.Scalar = "\u{17D2}"

    /// Vowels typed as two scalars (េ + ី for ើ), marks typed in the other
    /// order (ំ before ា or ុ) and a vowel typed before the subscript it
    /// follows (ស្រី្ត, never correct Khmer): common typos that render the same
    /// or nearly. Register shifters (៉ ៊) may precede a subscript, so stay.
    static func normalize(_ text: String) -> String {
        var s = Array(canonical(text).replacingScalars("េី", with: "ើ")
            .replacingScalars("េា", with: "ោ")
            .replacingScalars("ំា", with: "ាំ")
            .replacingScalars("ំុ", with: "ុំ").unicodeScalars)
        // A register shifter typed after its vowel goes before it.
        var i = 0
        while i + 1 < s.count {
            if isVowel(s[i]), s[i + 1].value == 0x17C9 || s[i + 1].value == 0x17CA {
                s.swapAt(i, i + 1)
                i += 2
            } else {
                i += 1
            }
        }
        // A vowel (or ័) typed before the subscripts it follows goes after them.
        i = 0
        while i < s.count {
            guard isVowel(s[i]) || s[i].value == 0x17D0 else { i += 1; continue }
            var end = i + 1
            while end + 1 < s.count, s[end] == coeng, (0x1780...0x17A2).contains(s[end + 1].value) { end += 2 }
            if end > i + 1 {
                s.insert(s.remove(at: i), at: end - 1)
                i = end
            } else {
                i += 1
            }
        }
        return String(String.UnicodeScalarView(s))
    }

    private static func isVowel(_ scalar: Unicode.Scalar) -> Bool {
        (0x17B6...0x17C5).contains(scalar.value)
    }

    /// Encodings of the same glyphs that are never the right one, made
    /// right with no guess: coeng RO stored after the other subscript, as
    /// Unicode wants and the dictionaries spell it (ស្ត្រ, not ស្រ្ត), and the
    /// deprecated independent vowels ឣ and ឤ (អ, អា).
    static func canonical(_ text: String) -> String {
        var s = Array(text.unicodeScalars)
        var i = 0
        while i + 3 < s.count {
            if s[i] == coeng, s[i + 1].value == 0x179A, s[i + 2] == coeng,
               (0x1780...0x17A2).contains(s[i + 3].value), s[i + 3].value != 0x179A {
                s.swapAt(i + 1, i + 3)
                i += 4
            } else {
                i += 1
            }
        }
        return String(String.UnicodeScalarView(s))
            .replacingScalars("\u{17A3}", with: "\u{17A2}")
            .replacingScalars("\u{17A4}", with: "\u{17A2}\u{17B6}")
    }

    /// Whether `a` and `b` render the same: they differ only in the mends that
    /// change no glyph (េី / ើ, េា / ោ, ំា / ាំ, ំុ / ុំ, canonical).
    static func looksSame(_ a: String, _ b: String) -> Bool {
        func shown(_ text: String) -> String {
            canonical(text).replacingScalars("េី", with: "ើ")
                .replacingScalars("េា", with: "ោ")
                .replacingScalars("ំា", with: "ាំ")
                .replacingScalars("ំុ", with: "ុំ")
        }
        return shown(a) == shown(b)
    }

    /// Mends are judged on this many scalars either side.
    static let mendWindow = 20

    /// `run` with each spot `normalize` would change mended where the mended
    /// text then reads as a dictionary word (judged on `mendWindow` scalars
    /// either side): what normalize changes is never correct Khmer, so it
    /// needs no guess. Elsewhere it stays as typed: a vowel before a
    /// subscript is also what a dropped consonant leaves (មា្រុក for មាស្រុក),
    /// and moving it wouldn't make a word.
    /// - Parameter segments: the dictionary segmentation of a piece of text.
    static func mend(_ run: String, segments: (String) -> [Segment]) -> String {
        var scalars = Array(canonical(run).unicodeScalars)
        var i = 0
        while i < scalars.count {
            guard let (length, fixed) = mendable(scalars, at: i) else {
                i += 1
                continue
            }
            var candidate = scalars
            candidate.replaceSubrange(i..<(i + length), with: fixed)
            let lo = max(0, i - mendWindow), hi = min(candidate.count, i + fixed.count + mendWindow)
            let pieces = segments(String(String.UnicodeScalarView(candidate[lo..<hi])))
            let start = i - lo, end = start + fixed.count
            var at = (hi - lo) - pieces.reduce(0) { $0 + $1.text.unicodeScalars.count }
            for piece in pieces {
                let next = at + piece.text.unicodeScalars.count
                if at <= start && end <= next {
                    if !piece.isUnknown { scalars = candidate }
                    break
                }
                at = next
            }
            i += 1
        }
        return String(String.UnicodeScalarView(scalars))
    }

    /// The spot `normalize` would change starting at `i`, as (its length,
    /// the mended scalars).
    private static func mendable(_ s: [Unicode.Scalar], at i: Int) -> (Int, [Unicode.Scalar])? {
        let pairs: [(Unicode.Scalar, Unicode.Scalar, [Unicode.Scalar])] = [
            ("េ", "ី", ["ើ"]), ("េ", "ា", ["ោ"]), ("ំ", "ា", ["ា", "ំ"]), ("ំ", "ុ", ["ុ", "ំ"]),
        ]
        if i + 1 < s.count, let pair = pairs.first(where: { $0.0 == s[i] && $0.1 == s[i + 1] }) {
            return (2, pair.2)
        }
        // A register shifter typed after the vowel (ម្យា៉ង for ម្យ៉ាង).
        if i + 1 < s.count, (0x17B6...0x17C5).contains(s[i].value), s[i + 1] == "\u{17C9}" || s[i + 1] == "\u{17CA}" {
            return (2, [s[i + 1], s[i]])
        }
        guard (0x17B6...0x17C5).contains(s[i].value) || s[i].value == 0x17D0 else { return nil }
        var j = i + 1
        while j + 1 < s.count, s[j] == coeng, (0x1780...0x17A2).contains(s[j + 1].value) { j += 2 }
        guard j > i + 1 else { return nil }
        return (j - i, Array(s[(i + 1)..<j]) + [s[i]])
    }

    /// The trailing span of `typed` that differs from `text`, and what
    /// replaces it; nil when they are the same.
    static func change(from typed: String, to text: String) -> (span: String, correction: String)? {
        let a = Array(typed.unicodeScalars), b = Array(text.unicodeScalars)
        guard a != b else { return nil }
        var p = 0
        while p < min(a.count, b.count) && a[p] == b[p] { p += 1 }
        return (String(String.UnicodeScalarView(a[p...])), String(String.UnicodeScalarView(b[p...])))
    }

    /// Folds spelling variants that are both correct (្ដ / ្ត, ឲ្យ / ឱ្យ), so
    /// neither is ever "corrected" into the other. Not `normalize`: what it
    /// mends is a typo, and folding it too made every such typo look like a
    /// correct variant, never corrected.
    static func fold(_ text: String) -> String {
        text.replacingScalars("្ដ", with: "្ត")
            .replacingScalars("ឲ", with: "ឱ")
    }

    /// One orthographic syllable: a base (consonant or independent vowel), up
    /// to two subscripts, a register shifter or robat, one dependent vowel,
    /// then signs; ៗ may follow the word. 98% of dictionary words match, and
    /// a third of typos don't.
    static func isWellFormed(_ text: String) -> Bool {
        let s = Array(text.unicodeScalars)
        var i = 0
        func take(_ matches: (UInt32) -> Bool) -> Bool {
            guard i < s.count, matches(s[i].value) else { return false }
            i += 1
            return true
        }
        func base(_ value: UInt32) -> Bool { (0x1780...0x17B3).contains(value) }
        var syllables = 0
        while take(base) {
            syllables += 1
            for _ in 0..<2 where i + 1 < s.count && s[i] == coeng && base(s[i + 1].value) { i += 2 }
            _ = take { $0 == 0x17C9 || $0 == 0x17CA || $0 == 0x17CC }
            _ = take { (0x17B6...0x17C5).contains($0) }
            while take({ (0x17C6...0x17D1).contains($0) || $0 == 0x17DD }) {}
        }
        while take({ $0 == 0x17D7 }) {}
        return syllables > 0 && i == s.count
    }

    private static func isBase(_ scalar: Unicode.Scalar) -> Bool {
        (0x1780...0x17B3).contains(scalar.value)
    }

    /// A vowel sign, mark or coeng: it belongs to the letter before it.
    static func isDependent(_ scalar: Unicode.Scalar) -> Bool {
        (0x17B6...0x17D3).contains(scalar.value) || scalar.value == 0x17DD
    }

    /// Whether replacing `spanLength` trailing scalars would cut a consonant
    /// from its subscript (ល|្មុត must not become ល|មុត), at either end.
    static func splitsSubscript(_ run: [Unicode.Scalar], spanLength: Int) -> Bool {
        let start = run.count - spanLength
        return run[start] == coeng || run.last == coeng || (start > 0 && run[start - 1] == coeng)
    }

    /// The start of the syllable containing `run[index]`: back to a base
    /// character that isn't a subscript.
    static func syllableStart(_ run: [Unicode.Scalar], _ index: Int) -> Int {
        var index = index
        while index > 0 && !(isBase(run[index]) && run[index - 1] != coeng) {
            index -= 1
        }
        return index
    }

    // MARK: - Known misspellings

    /// Old or wrong spellings with a standard form (the 21 after the first 15
    /// are spellings neither reference dictionary has). Whole words only; the
    /// standard form must itself be a safe correction.
    static let knownMisspellings: [String: String] = [
        "សំរាប់": "សម្រាប់", "សំរេច": "សម្រេច", "សំរួល": "សម្រួល", "សំរាល": "សម្រាល",
        "សំរាក": "សម្រាក", "សំរស់": "សម្រស់", "ជំរើស": "ជម្រើស", "ជំរះ": "ជម្រះ",
        "ទំរង់": "ទម្រង់", "ទំរាំ": "ទម្រាំ", "គំរោង": "គម្រោង", "ចំនាយ": "ចំណាយ",
        "ចំនាំ": "ចំណាំ", "ចំនី": "ចំណី", "អនុញាតិ": "អនុញ្ញាត",
        // Spellings neither the Khmer Dictionary 2022 nor Chuon Nath's has,
        // approved by hand (tools/khmer_ngrams: build/khmer-standard-candidates.tsv).
        "អោយ": "ឱ្យ", "ច័ន្ទ": "ចន្ទ", "សម្លេង": "សំឡេង",
        "ប៉ូលីស": "ប៉ូលិស", "ប្រសិទ្ធិ": "ប្រសិទ្ធ", "ដុល្លា": "ដុល្លារ", "កំពស់": "កម្ពស់",
        "អារម្មណ": "អារម្មណ៍", "កុម្មុយនិស្ត": "កុម្មុយនីស្ត", "ខ្មាស់": "ខ្មាស", "កំសត់": "កម្សត់",
        "អោប": "ឱប", "កុម្ភះ": "កុម្ភៈ", "ឧទាហរណ": "ឧទាហរណ៍", "សំលាញ់": "សម្លាញ់",
        "សំរិត": "សម្រិត", "រមណីដ្ឋាន": "រមណីយដ្ឋាន", "អង្គ្លេស": "អង់គ្លេស", "ខ្ចិល": "ខ្ជិល",
        "អភព្វ": "អភ័ព្វ", "ឧបនិស្សយ": "ឧបនិស្ស័យ",
    ]

    /// `run` with each known misspelling standardized, anywhere in it, since
    /// Khmer is seldom spaced (ធ្វើអោយគេ): spans of whole segments only, so
    /// ចំនាយ inside a longer unknown word is left alone. A fix becomes one
    /// known segment, so the typos around it are judged as usual. As you type
    /// (`settled`) only where a whole segment follows, as in `correctRun`.
    /// - Parameter segments: the dictionary segmentation of `run`'s tail.
    static func standardize(run: String, segments: [Segment], settled: Bool = false,
                            isKept: (String) -> Bool = { _ in false }) -> (run: String, segments: [Segment]) {
        let last = segments.count - (settled ? 3 : 1)
        var out: [Segment] = []
        var i = 0
        next: while i < segments.count {
            for k in stride(from: min(maxMerged, segments.count - i), through: 1, by: -1) where i + k - 1 <= last {
                let span = segments[i..<(i + k)].map(\.text).joined()
                // ដុល្លា|រក... already goes on as ដុល្លារ: nothing to fix.
                let rest = segments[(i + k)...].map(\.text).joined()
                if let fix = knownMisspellings[span], !isKept(span),
                   !(fix.hasPrefix(span) && rest.hasPrefix(String(fix.dropFirst(span.count)))) {
                    out.append(Segment(text: fix, isUnknown: false))
                    i += k
                    continue next
                }
            }
            out.append(segments[i])
            i += 1
        }
        guard out != segments else { return (run, segments) }
        let covered = segments.reduce(0) { $0 + $1.text.unicodeScalars.count }
        let head = String(String.UnicodeScalarView(run.unicodeScalars.dropLast(covered)))
        return (head + out.map(\.text).joined(), out)
    }

    // MARK: - Decision

    /// The correction candidates for the end of `run`, or nil when the tail
    /// reads fine (the common case: every correctly typed word exits here).
    /// - Parameters:
    ///   - segments: the dictionary segmentation of `run`'s tail.
    ///   - prevOne, prevTwo: the n-gram context before the run ("<s>" at a
    ///     sentence start).
    ///   - isVariantOfKnown: whether a folded spelling is a dictionary word.
    ///   - next: the known word typed after `run`, if any: it scores the
    ///     candidates too.
    ///   - search: dictionary words within `searchTolerance` keyboard-aware edits.
    ///   - ngramCounts: counts for keys of one n-gram order (1, 2 or 3).
    static func analyze(run: String, segments: [Segment], prevOne: String, prevTwo: String,
                        next: String? = nil, maxWordScalars: Int,
                        isVariantOfKnown: (String) -> Bool,
                        search: (String) -> [(word: String, distance: Int)],
                        ngramCounts: (_ keys: [String], _ gram: Int32) -> [String: Int]) -> Analysis? {
        let scalars = Array(run.unicodeScalars)
        let tail = segments.suffix(unknownWithin)
        guard let firstUnknown = tail.firstIndex(where: \.isUnknown) else { return nil }
        let context = [prevOne, prevTwo] + segments.map(\.text)

        var raw: [(span: String, word: String, distance: Int, prevOne: String, prevTwo: String)] = []
        var span = ""
        var spanLength = 0
        for k in 1...min(maxMerged, segments.count) {
            let segment = segments[segments.count - k]
            span = segment.text + span
            spanLength += segment.text.unicodeScalars.count
            if spanLength > maxWordScalars + 1 { break }
            if segments.count - k > firstUnknown { continue }   // must cover the unknown chunk
            if isVariantOfKnown(fold(span)) { return nil }
            if splitsSubscript(scalars, spanLength: spanLength) { continue }
            // No Khmer word starts with a vowel sign or mark: a chunk like ុីន
            // is the end of a word cut off by a dictionary word (ម៉ាស|ុីន), so
            // it's judged only with the chunk before it, never alone against
            // common words (មុន).
            if let first = span.unicodeScalars.first, isDependent(first) { continue }
            let before = context.dropLast(k)
            let (one, two) = (before[before.count - 2], before[before.count - 1])
            for hit in search(normalize(span)) {
                // A known misspelling found (ដុល្លា) stands for its standard form.
                raw.append((span, knownMisspellings[hit.word] ?? hit.word, hit.distance, one, two))
            }
        }

        let tailLength = segments.suffix(maxMerged).reduce(0) { $0 + $1.text.unicodeScalars.count }
        let tailStart = syllableStart(scalars, max(scalars.count - tailLength, 0))
        let tailText = String(String.UnicodeScalarView(scalars[tailStart...]))
        let isIllFormed = !isWellFormed(tailText)

        // Stupid-backoff P(word | context): trigram, then 0.4 × bigram, then
        // 0.16 × unigram; times P(next | word): bigram, then 0.4 × unigram.
        // Three batched lookups for all candidates.
        let uni = ngramCounts(Array(Set(raw.map(\.word) + raw.map(\.prevTwo) + ["<s>"] + [next].compactMap { $0 })), 1)
        let bi = ngramCounts(Array(Set(raw.map { "\($0.prevOne) \($0.prevTwo)" }
                                         + raw.map { "\($0.prevTwo) \($0.word)" }
                                         + (next.map { next in raw.map { "\($0.word) \(next)" } } ?? []))), 2)
        let tri = ngramCounts(Array(Set(raw.map { "\($0.prevOne) \($0.prevTwo) \($0.word)" })), 3)
        let total = Double(uni["<s>"] ?? 1)
        let candidates = raw.map { c -> Candidate in
            let probability: Double
            if let t = tri["\(c.prevOne) \(c.prevTwo) \(c.word)"], let pair = bi["\(c.prevOne) \(c.prevTwo)"] {
                probability = Double(t) / Double(pair)
            } else if let b = bi["\(c.prevTwo) \(c.word)"], let single = uni[c.prevTwo] {
                probability = 0.4 * Double(b) / Double(single)
            } else {
                probability = 0.16 * Double(uni[c.word] ?? 0) / total
            }
            var following = 1.0
            if let next {
                if let b = bi["\(c.word) \(next)"], let single = uni[c.word] {
                    following = Double(b) / Double(single)
                } else {
                    following = 0.4 * Double(uni[next] ?? 0) / total
                }
            }
            return Candidate(span: c.span, word: c.word, distance: c.distance,
                             count: uni[c.word] ?? 0, contextProbability: probability * following)
        }
        return Analysis(isIllFormed: isIllFormed, candidates: candidates)
    }

    /// Every typo in the last `maxReach` segments of the run fixed at once, as
    /// (typed span, correction): the span runs from the first fix to the end
    /// of the run. Each unknown chunk is decided as if space were pressed
    /// right after it or after the next segment, and left alone when the two
    /// disagree. A known segment after the span scores the candidates too.
    /// An unknown chunk with another within the next `unknownWithin`
    /// segments is the same misspelled word (ឆ្|នា|ា), decided at its last
    /// chunk. A fix never reaches back into an earlier one. Nil when nothing
    /// changes.
    /// - Parameters:
    ///   - segments: the dictionary segmentation of `run`'s tail.
    ///   - settled: as you type, before any space. The last segment is the
    ///     word being typed and is never touched; a chunk is decided only once
    ///     a whole segment follows its span, so always with the inside-the-run
    ///     margins, and `maxReach` counts back from the word being typed.
    ///   - isKept: spans the user kept over a correction, left as typed.
    ///   - analyze: `analyze` for a prefix of the run, its segments and the
    ///     known word after it.
    static func correctRun(run: String, segments: [Segment], thresholds t: Thresholds = .shipped,
                           settled: Bool = false, slips: SlipModel? = nil, isKept: (String) -> Bool,
                           analyze: (_ prefix: String, _ segments: [Segment], _ next: String?) -> Analysis?)
        -> (span: String, correction: String)? {
        let scalars = Array(run.unicodeScalars)
        func text(_ range: some RangeExpression<Int>) -> String {
            String(String.UnicodeScalarView(scalars[range]))
        }
        var ends: [Int] = []
        var end = scalars.count - segments.reduce(0) { $0 + $1.text.unicodeScalars.count }
        for segment in segments {
            end += segment.text.unicodeScalars.count
            ends.append(end)
        }
        var inside = t
        inside.margin *= t.midScale
        inside.illFormedMargin *= t.midScale

        // The last segment a span may end at.
        let last = segments.count - (settled ? 3 : 1)
        var fixes: [(start: Int, end: Int, word: String)] = []
        for u in segments.indices.suffix(settled ? maxReach + 1 : maxReach) where segments[u].isUnknown
            && !segments[(u + 1)..<min(u + 1 + unknownWithin, segments.count)].contains(where: \.isUnknown) {
            let done = fixes.last?.end ?? 0
            var options: [(start: Int, end: Int, word: String)] = []
            // A span ending just before a subscript would cut it off too.
            for e in [u, u + 1] where e <= last
                && !(e + 1 < segments.count && segments[e + 1].text.unicodeScalars.first == coeng) {
                let after = e + 1 < segments.count && !segments[e + 1].isUnknown ? segments[e + 1].text : nil
                guard let fix = decide(analyze(text(..<ends[e]), Array(segments[...e]), after),
                                       thresholds: ends[e] == scalars.count ? t : inside, slips: slips),
                      !isKept(fix.span) else { continue }
                let start = ends[e] - fix.span.unicodeScalars.count
                if start >= done { options.append((start, ends[e], fix.correction)) }
            }
            guard let fix = options.first,
                  Set(options.map { text(..<$0.start) + $0.word + text($0.end...) }).count == 1 else { continue }
            fixes.append(fix)
        }
        guard let first = fixes.first else { return nil }
        var correction = "", index = first.start
        for fix in fixes {
            correction += text(index..<fix.start) + fix.word
            index = fix.end
        }
        return (text(first.start...), correction + text(index...))
    }

    /// The correction to apply, or nil to leave the text as typed. Candidates
    /// score P(word | context) × editPenalty^distance (a noisy channel); the
    /// best must beat every other word by `margin`.
    static func decide(_ analysis: Analysis?, thresholds t: Thresholds = .shipped,
                       slips: SlipModel? = nil) -> (span: String, correction: String)? {
        guard let analysis else { return nil }
        let slips = slips?.factors.isEmpty == false ? slips : nil
        var best: [String: (score: Double, candidate: Candidate, slips: Double)] = [:]
        for c in analysis.candidates {
            // The noisy channel: learned slips, else editPenalty per edit.
            let channel = slips?.channel(span: c.span, word: c.word, editPenalty: t.editPenalty)
                ?? pow(t.editPenalty, Double(c.distance))
            let score = c.contextProbability * channel
            if score > best[c.word]?.score ?? -1 { best[c.word] = (score, c, log(channel) / log(t.editPenalty)) }
        }
        // Ties break by word so the pick is deterministic.
        let ranked = best.values.sorted { ($0.score, $1.candidate.word) > ($1.score, $0.candidate.word) }
        // A zero score is no evidence, and would "win" a tie with another.
        guard let top = ranked.first, top.score > 0 else { return nil }
        let c = top.candidate
        // Truncating the span is how an unknown compound (តិណ|ជាតិ), a
        // reduplication (នៅៗ) or the next word's first letters look, not a typo.
        // Compared by scalar: a word can end inside one of the span's clusters.
        let span = Array(c.span.unicodeScalars), word = Array(c.word.unicodeScalars)
        if span.starts(with: word) || span.reversed().starts(with: word.reversed()) { return nil }
        let spanScalars = span.count
        guard c.count >= t.minCount, spanScalars >= t.minScalars else { return nil }
        if !analysis.isIllFormed && (slips == nil ? c.distance > 1 && spanScalars < t.twoEditMinScalars
                                                  : top.slips > t.slipGate + 1e-9) { return nil }
        if ranked.count > 1,
           top.score < (analysis.isIllFormed ? t.illFormedMargin : t.margin) * ranked[1].score {
            return nil
        }
        return (c.span, c.word)
    }
}
