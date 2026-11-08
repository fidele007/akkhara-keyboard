//
//  SwipeDecoder.swift
//  AkkharaKit
//
//  Turns a finger path into ranked words.
//
//  The approach is template scoring: build the ideal path each candidate word
//  would trace through the key centres, resample both to the same point count,
//  and measure how far apart they are. There is deliberately no corner or
//  velocity-minimum detection — inferring "intended keys" from the path is the
//  fragile part of gesture decoding (a word whose keys fall in a straight line
//  has no corners to find), and skipping it is both more robust and less code.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct SwipeDecoder {

    struct Weights {
        var shape: CGFloat
        var location: CGFloat
        var frequency: CGFloat
        var context: CGFloat
        /// Pulled toward words that double a letter where the finger paused, and
        /// away from those that don't ("too" over "to" after a pause on o).
        var dwell: CGFloat = 1.0
        /// How much of a miss along the path's heading counts (1 = all), as
        /// Nintype stretches keys along the motion. A finger cuts corners and
        /// overshoots along its heading, rarely across it. 0.2 of 0 ... 1 on
        /// SwipeBenchmark: human-like Khmer swipes 66 → 82% top-1, English
        /// about +25 points; the lexicon accuracy test lost 0.6 (two-key
        /// words). A vertical dead zone (Nintype's 0.3 key) lost everywhere.
        var along: CGFloat = 0.2
        // Nintype's other path penalties were tried as extra terms and lost on
        // human-like swipes at every weight (2026-11-08): length mismatch
        // (-3 to -13 points), letters the path never came near (-1 to -8, cut
        // corners look like skips) and revisited keys (-2 to -16). The template
        // distance already prices what they measure.

        /// Tuned 2026-09-13 against `testAccuracyOverTheShippedKhmerLexicon`:
        /// a 500-word frequency-weighted sample of the real lexicon on the real
        /// NiDA geometry took top-1 from 45.2% to 86.8% and top-3 from 73.0% to
        /// 98.2%. The two findings behind these numbers:
        ///
        /// - `location` was badly underweighted and `frequency` badly
        ///   overweighted. A high frequency weight makes the decoder return
        ///   common words confidently for paths that did not trace them, which
        ///   is the failure users notice most.
        /// - `shape` matters far less than expected once location dominates;
        ///   0.25 and 1.0 differ by two words in 500. It is kept non-zero
        ///   because removing it entirely costs 60 points of top-1.
        ///
        /// `context` is the one weight NOT measured here — the harness has no
        /// preceding word, so its bigram lookup always returns 0. It is set to
        /// 3x `frequency`: enough for context to matter, short of letting it
        /// override the geometry.
        static let `default` = Weights(shape: 0.5, location: 2.0, frequency: 0.05, context: 0.15)
    }

    let lexicon: SwipeLexicon
    let keyCentres: [CGPoint]
    var weights: Weights

    /// Typical distance between neighbouring key centres, used to express
    /// location distance in key widths so the weights stay meaningful across
    /// device sizes and orientations.
    let keyPitch: CGFloat

    init(lexicon: SwipeLexicon, keyCentres: [CGPoint], weights: Weights = .default) {
        self.lexicon = lexicon
        self.keyCentres = keyCentres
        self.weights = weights
        self.keyPitch = Self.pitch(of: keyCentres)
    }

    /// Median nearest-neighbour distance among the key centres. Median, not
    /// mean: row ends and the wide keys would drag a mean around.
    static func pitch(of centres: [CGPoint]) -> CGFloat {
        guard centres.count > 1 else { return 1 }
        let nearest = centres.map { point in
            centres.filter { $0 != point }
                .map { SwipePath.distance(point, $0) }
                .min() ?? 1
        }
        return nearest.sorted()[nearest.count / 2]
    }

    // MARK: - Geometry

    /// The ideal path for a key sequence: straight lines through the key
    /// centres, resampled like any real path so the two are comparable.
    func template(for keys: [Int]) -> [CGPoint] {
        let points = keys.compactMap { keyCentres.indices.contains($0) ? keyCentres[$0] : nil }
        return SwipePath.resample(points)
    }

    /// The `count` key indices whose centres sit closest to `point`.
    ///
    /// Nearest-by-distance rather than grid adjacency: it needs no row/column
    /// topology and copes with the layout's variable key widths and the
    /// centred rows that do not fill the full width.
    func nearestKeys(to point: CGPoint, count: Int) -> Set<Int> {
        let ranked = keyCentres.indices.sorted {
            SwipePath.distance(keyCentres[$0], point) < SwipePath.distance(keyCentres[$1], point)
        }
        return Set(ranked.prefix(count))
    }

    /// Mean distance between a resampled path and a template, in points,
    /// forgiving misses along the template's heading (Nintype's `xForgivenLength`).
    func locationCost(_ path: [CGPoint], _ template: [CGPoint]) -> CGFloat {
        guard weights.along < 1 else { return SwipePath.locationDistance(path, template) }
        guard path.count == template.count, !path.isEmpty else { return .greatestFiniteMagnitude }
        let n = path.count
        var total: CGFloat = 0
        for i in 0 ..< n {
            var dx = path[i].x - template[i].x, dy = path[i].y - template[i].y
            let a = template[max(i - 1, 0)], b = template[min(i + 1, n - 1)]
            let hx = b.x - a.x, hy = b.y - a.y, h = (hx * hx + hy * hy).squareRoot()
            // Where the finger landed and lifted is reliable: only samples between are forgiven.
            if h > 0, i > 0, i < n - 1 {
                let ux = hx / h, uy = hy / h, along = dx * ux + dy * uy
                dx -= (1 - weights.along) * along * ux
                dy -= (1 - weights.along) * along * uy
            }
            total += (dx * dx + dy * dy).squareRoot()
        }
        return total / CGFloat(n)
    }

    /// Pauses pull toward words that double the paused key's letter and away
    /// from words that double nothing paused on, each by the pause's strength.
    func dwellCost(keys: [UInt8], pauses: [SwipeDwell]) -> CGFloat {
        guard !pauses.isEmpty else { return 0 }
        let repeats = Set(zip(keys, keys.dropFirst()).filter { $0 == $1 }.map { Int($0.0) })
        var matched: CGFloat = 0, strongest: CGFloat = 0
        for pause in pauses {
            strongest = max(strongest, pause.strength)
            if let key = nearestKeys(to: pause.point, count: 1).first, repeats.contains(key) {
                matched = max(matched, pause.strength)
            }
        }
        return weights.dwell * (matched > 0 ? -matched : strongest)
    }

    // MARK: - Decoding

    /// Ranked words for a finger path, best first.
    ///
    /// `bigramCount` supplies the frequency of `(previous word, candidate)` so
    /// context can outrank raw popularity; it defaults to no context, which
    /// makes the decoder usable in tests and before the database is ready.
    ///
    /// `prefix` is letters already tapped for this word: the path then traces
    /// only the rest, and only words starting with the prefix are offered,
    /// each returned whole with the prefix as typed ("Un" + swipe → "Unbelievable").
    func decode(path: [CGPoint],
                prefix: String = "",
                suffix: String = "",
                pauses: [SwipeDwell] = [],
                forced: [CGPoint] = [],
                limit: Int = 6,
                bigramCount: (String) -> Int = { _ in 0 }) -> [String] {
        scored(path: path, prefix: prefix, suffix: suffix, pauses: pauses, forced: forced, limit: limit, bigramCount: bigramCount).map(\.word)
    }

    /// `decode` with each word's score (lower is better), so a caller can
    /// weigh a prefixed decode against a fresh one for the same path.
    ///
    /// `suffix` is letters tapped right after the swipe: the path traces only
    /// the middle, and only words ending in the suffix are offered ("guess"
    /// from a g-u-e-s swipe plus a tapped "s", where "hues" fits the path as
    /// well).
    ///
    /// `forced` is points tapped by a second finger mid-swipe: each names a
    /// letter the word must contain, unless no word does.
    func scored(path: [CGPoint],
                prefix: String = "",
                suffix: String = "",
                pauses: [SwipeDwell] = [],
                forced: [CGPoint] = [],
                limit: Int = 6,
                bigramCount: (String) -> Int = { _ in 0 }) -> [(word: String, score: CGFloat)] {
        // A path needs real extent: a tap or a stationary touch is not a swipe.
        guard path.count > 1, SwipePath.length(of: path) > keyPitch / 2 else { return [] }
        guard let start = path.first, let end = path.last else { return [] }

        let resampled = SwipePath.resample(path)
        let normalised = SwipePath.normalized(resampled)
        let startKeys = nearestKeys(to: start, count: 4)
        var endKeys = nearestKeys(to: end, count: 4)

        // Endpoints are the most reliable thing a swipe reports, so they drive
        // pruning — with their three nearest neighbours each to forgive a
        // sloppy finger. The length range admits every bucket for those
        // endpoints; the longest Khmer unigram is 24 scalars.
        let typedKeys: Int
        var firstKeys = startKeys
        var lengths = 1 ... 24
        var tail: [Int] = []
        if !suffix.isEmpty {
            guard let keys = lexicon.keySequence(of: suffix.lowercased()) else { return [] }
            tail = keys
            endKeys = [keys[keys.count - 1]]
        }
        let lowerPrefix = prefix.lowercased()
        if prefix.isEmpty {
            typedKeys = 0
        } else {
            // A prefixed word is bucketed by the prefix's first key; the path
            // starts on the key after the prefix instead.
            // Keys carry lowercase labels; "Un" is typed on the same keys as "un".
            guard let keys = lexicon.keySequence(of: lowerPrefix), keys.count < 24 else { return [] }
            typedKeys = keys.count
            firstKeys = [keys[0]]
            lengths = keys.count + 1 + tail.count ... 24
        }
        let forcedKeys = Set(forced.compactMap { nearestKeys(to: $0, count: 1).first })
        let candidates = lexicon.candidates(firstKeys: firstKeys, lastKeys: endKeys, lengths: lengths)
            .filter { entry in
                let word = entry.word.lowercased()
                if !prefix.isEmpty {
                    guard word.hasPrefix(lowerPrefix), startKeys.contains(Int(entry.keys[typedKeys])) else { return false }
                }
                if !forcedKeys.isEmpty, !forcedKeys.allSatisfy({ entry.keys.contains(UInt8($0)) }) { return false }
                if !suffix.isEmpty {
                    guard entry.keys.count > typedKeys + tail.count,
                          entry.keys.suffix(tail.count).map(Int.init) == tail else { return false }
                }
                return true
            }

        let scored = candidates.map { entry -> (word: String, score: CGFloat) in
            let template = template(for: entry.keys.dropFirst(typedKeys).dropLast(tail.count).map(Int.init))
            let location = locationCost(resampled, template) / keyPitch
            let shape = SwipePath.locationDistance(normalised, SwipePath.normalized(template))
            // log(1 + n) on both counts: raw frequencies span several orders
            // of magnitude and would otherwise swamp the distance terms, and an
            // unseen bigram scores 0 — neutral, not penalised.
            let frequency = log(1 + CGFloat(entry.count))
            let context = log(1 + CGFloat(bigramCount(entry.word)))
            // The prefix keeps the case it was typed in.
            let word = prefix.isEmpty ? entry.word
                : prefix + String(entry.word.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
            let doubled = dwellCost(keys: entry.keys, pauses: pauses)
            return (word,
                    weights.shape * shape
                    + weights.location * location
                    - weights.frequency * frequency
                    - weights.context * context
                    + doubled)
        }

        var seen = Set<String>()
        let ranked = Array(scored.sorted { $0.score < $1.score }
            .filter { seen.insert($0.word).inserted }
            .prefix(limit))
        if ranked.isEmpty, !forcedKeys.isEmpty {
            return self.scored(path: path, prefix: prefix, suffix: suffix, pauses: pauses, limit: limit, bigramCount: bigramCount)
        }
        return ranked
    }
}
