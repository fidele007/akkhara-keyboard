//
//  SwipeMultiStroke.swift
//  AkkharaKit
//
//  Decoding when several fingers each trace part of one word.
//
//  `SwipeDecoder.scored(path:)` takes ONE path, so the keyboard used to merge
//  the fingers' strokes into one by cutting each stroke where the next finger
//  landed. When fingers overlap in time that throws away the tail of the first
//  stroke. Here each stroke is kept and the candidate's key sequence is split
//  into one contiguous chunk per stroke (a small DP), each chunk scored
//  against its own stroke.
//
//  Every non-default behaviour is a switch in `SwipeMultiOptions` so the
//  variants can be benchmarked against each other (see SwipeBenchmark).
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct SwipeStroke {
    var points: [CGPoint]
    var times: [Double]
}

struct SwipeMultiOptions {
    /// A second finger's tap is a soft cost (distance to the nearest letter of
    /// the word, in key widths, capped at 3) instead of "the word must contain
    /// this key". 0.5 was the best of 0.15 ... 0.75 across mistap rates 0 - 50%
    /// and jitter 0.25 / 0.4 (see SwipeBenchmark).
    var softTaps = true
    var tapWeight: CGFloat = 0.5
    /// Cost of two neighbouring chunks sharing a key.
    var sharedKeyCost: CGFloat = 0.3
    /// Reject chunk/stroke pairs whose lengths disagree wildly.
    var lengthPrune = true
    /// A stroke's first and last key must be among the keys nearest where it began and ended
    /// (0 = no limit). Skips most of the split search.
    var endpointKeys = 8
}

extension SwipeDecoder {

    /// Ranked words for several strokes (ordered or not), best first.
    /// One stroke without soft taps is exactly `scored(path:)`.
    ///
    /// `prefix` and `suffix` are letters tapped before and after the swipe, as in
    /// `scored(path:)`: the strokes trace only the middle, and words are returned
    /// whole with the prefix as typed.
    func scoredStrokes(_ input: [SwipeStroke],
                       prefix: String = "",
                       suffix: String = "",
                       options: SwipeMultiOptions = SwipeMultiOptions(),
                       limit: Int = 6,
                       bigramCount: (String) -> Int = { _ in 0 }) -> [(word: String, score: CGFloat)] {
        let ordered = input.filter { !$0.points.isEmpty }
            .sorted { ($0.times.first ?? 0) < ($1.times.first ?? 0) }
        let isTap: (SwipeStroke) -> Bool = { $0.points.count < 2 || SwipePath.length(of: $0.points) < keyPitch / 2 }
        let swipes = ordered.filter { !isTap($0) }
        var taps = ordered.filter(isTap)
        guard !swipes.isEmpty else { return [] }
        // Where any finger paused, for doubled letters, as in `scored(path:)`.
        let pauses = swipes.flatMap { SwipePath.dwells($0.points, times: $0.times, radius: keyPitch * 0.3) }

        // Taps landing as the last stroke lifts or after (lookin + a finger on g; impo, rta, then n, t)
        // are the word's last letters in landing order, not letters somewhere in it.
        var closing: [CGPoint] = []
        if options.softTaps, suffix.isEmpty, let end = swipes.compactMap({ $0.times.last }).max() {
            closing = taps.filter { ($0.times.first ?? 0) >= end - 0.05 }.map { $0.points[0] }
            taps.removeAll { ($0.times.first ?? 0) >= end - 0.05 }
        }

        if swipes.count == 1 && closing.isEmpty && (!options.softTaps || taps.isEmpty) {
            return scored(path: swipes[0].points, prefix: prefix, suffix: suffix, pauses: pauses, forced: taps.compactMap(\.points.first), limit: limit, bigramCount: bigramCount)
        }

        let m = swipes.count
        guard let start = swipes.first?.points.first,
              let end = swipes.max(by: { ($0.times.first ?? 0) < ($1.times.first ?? 0) })?.points.last else { return [] }

        let hardKeys = options.softTaps ? [] : taps.compactMap { nearestKeys(to: $0.points[0], count: 1).first }
        let startKeys = nearestKeys(to: start, count: 4)
        var firstKeys = startKeys
        var lastKeys = nearestKeys(to: end, count: 4)
        var shortest = m
        var tail: [Int] = []
        if !suffix.isEmpty {
            guard let keys = lexicon.keySequence(of: suffix.lowercased()) else { return [] }
            tail = keys
            lastKeys = [keys[keys.count - 1]]
            shortest = m + tail.count
        }
        let lowerPrefix = prefix.lowercased()
        var typedKeys = 0
        if !prefix.isEmpty {
            // A prefixed word is bucketed by the prefix's first key; the strokes
            // start on the key after the prefix instead.
            guard let keys = lexicon.keySequence(of: lowerPrefix), keys.count < 24 else { return [] }
            typedKeys = keys.count
            firstKeys = [keys[0]]
            shortest = typedKeys + m + tail.count
        }
        var closeKeys = Set<Int>()
        if let last = closing.last {
            closeKeys = Set(nearestKeys(to: last, count: 3))
            shortest += closing.count
        }
        guard shortest <= 24 else { return [] }
        let candidates = lexicon.candidates(firstKeys: firstKeys, lastKeys: closing.isEmpty ? lastKeys : closeKeys, lengths: shortest ... 24)
            .filter { entry in
                if !prefix.isEmpty {
                    guard entry.word.lowercased().hasPrefix(lowerPrefix), startKeys.contains(Int(entry.keys[typedKeys])) else { return false }
                }
                if !suffix.isEmpty, entry.keys.suffix(tail.count).map(Int.init) != tail { return false }
                return hardKeys.allSatisfy { entry.keys.contains(UInt8($0)) }
            }
        guard !candidates.isEmpty else {
            return options.softTaps ? [] : scored(path: swipes[0].points, prefix: prefix, suffix: suffix, pauses: pauses, limit: limit, bigramCount: bigramCount)
        }

        // Per-stroke facts that do not depend on the candidate.
        let resampled = swipes.map { SwipePath.resample($0.points) }
        let normalised = resampled.map { SwipePath.normalized($0) }
        let lengths = swipes.map { SwipePath.length(of: $0.points) }
        let totalLength = max(lengths.reduce(0, +), keyPitch)
        let strokeStarts = swipes.map { options.endpointKeys > 0 ? nearestKeys(to: $0.points[0], count: options.endpointKeys) : Set(keyCentres.indices) }
        let strokeEnds = swipes.map { options.endpointKeys > 0 ? nearestKeys(to: $0.points[$0.points.count - 1], count: options.endpointKeys) : Set(keyCentres.indices) }
        let results = candidates.map { entry -> (word: String, score: CGFloat) in
            let keys = entry.keys.dropFirst(typedKeys).dropLast(tail.count + closing.count).map(Int.init)
            let n = keys.count
            var chunkCache: [Int: CGFloat] = [:]

            func chunkCost(_ i: Int, _ a: Int, _ b: Int) -> CGFloat {
                let id = (i * 32 + a) * 32 + b
                if let cached = chunkCache[id] { return cached }
                let points = keys[a ..< b].compactMap { keyCentres.indices.contains($0) ? keyCentres[$0] : nil }
                let chunkLength = SwipePath.length(of: points)
                let share = max(lengths[i], keyPitch / 2) / totalLength
                var cost = CGFloat.infinity
                guard strokeStarts[i].contains(keys[a]), strokeEnds[i].contains(keys[b - 1]) else { chunkCache[id] = cost; return cost }
                let ratio = chunkLength / max(lengths[i], keyPitch / 2)
                if !options.lengthPrune || (b - a == 1 && lengths[i] < 1.6 * keyPitch) || (b - a > 1 && ratio > 0.4 && ratio < 2.5) {
                    let template = SwipePath.resample(points)
                    let location = weights.location * locationCost(resampled[i], template) / keyPitch
                    let shape = b - a > 1 ? SwipePath.locationDistance(normalised[i], SwipePath.normalized(template)) : 0
                    cost = share * (weights.shape * shape + location)
                }
                chunkCache[id] = cost
                return cost
            }

            // dp[i][j]: cheapest way to give the first i strokes the first j keys.
            var dp = Array(repeating: Array(repeating: CGFloat.infinity, count: n + 1), count: m + 1)
            dp[0][0] = 0
            for i in 0 ..< m {
                for j in 0 ... n where dp[i][j].isFinite {
                    for a in [j, j - 1] where a >= 0 && (a == j || (i > 0 && j > 0)) {
                        guard a < n else { continue }
                        let extra: CGFloat = a < j ? options.sharedKeyCost : 0
                        for b in (a + 1) ... n {
                            let cost = chunkCost(i, a, b)
                            if cost.isFinite, dp[i][j] + cost + extra < dp[i + 1][b] { dp[i + 1][b] = dp[i][j] + cost + extra }
                        }
                    }
                }
            }
            var total = dp[m][n]
            if total.isFinite {
                for (tap, key) in zip(closing, entry.keys.suffix(closing.count)) where keyCentres.indices.contains(Int(key)) {
                    total += options.tapWeight * min(SwipePath.distance(tap, keyCentres[Int(key)]) / keyPitch, 3)
                }
            }

            if options.softTaps, total.isFinite, !taps.isEmpty {
                for tap in taps {
                    let best = keys.map { SwipePath.distance(tap.points[0], keyCentres[$0]) / keyPitch }.min() ?? 3
                    total += options.tapWeight * min(best, 3)
                }
            }

            let frequency = log(1 + CGFloat(entry.count))
            let context = log(1 + CGFloat(bigramCount(entry.word)))
            // The prefix keeps the case it was typed in.
            let word = prefix.isEmpty ? entry.word
                : prefix + String(entry.word.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
            return (word, total - weights.frequency * frequency - weights.context * context + dwellCost(keys: entry.keys, pauses: pauses))
        }

        var seen = Set<String>()
        return Array(results.filter { $0.score.isFinite }.sorted { $0.score < $1.score }
            .filter { seen.insert($0.word).inserted }.prefix(limit))
    }
}
