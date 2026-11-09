//
//  NintypeDecoder.swift
//  AkkharaKit
//
//  The Nintype-style engine: every touch, taps included, becomes points on one
//  shared timeline, and a best-first search over a trie of the lexicon's key
//  sequences finds the words they spell. A second engine beside SwipeDecoder
//  (the Current one), chosen in Developer settings; same result shape.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Which decoder turns a swipe into words (Developer settings, App Group key `key_swipe_engine`).
enum SwipeEngineChoice: String {
    case current, nintype
}

struct NintypeDecoder {
    let lexicon: SwipeLexicon
    let keyCentres: [CGPoint]
    let keyPitch: CGFloat
    let trie: NTTrie
    private let boardWidth: CGFloat

    /// How strongly a word's prior counts against the path (the prior is raised to this).
    /// ponytail: tuned by hand on the benchmark; Nintype multiplies its byte prior in directly.
    var priorWeight = 0.25
    var beamWidth = 64

    /// `trie` is built from the lexicon when not given; the keyboard passes a cached one,
    /// since a decoder is made for every swipe.
    init(lexicon: SwipeLexicon, keyCentres: [CGPoint], trie: NTTrie? = nil) {
        self.lexicon = lexicon
        self.keyCentres = keyCentres
        keyPitch = SwipeDecoder.pitch(of: keyCentres)
        self.trie = trie ?? NTTrie(entries: lexicon.entries)
        boardWidth = (keyCentres.map(\.x).max() ?? 0) + (keyCentres.map(\.x).min() ?? 0)
    }

    /// Ranked words for every touch of one word (swipes and one-point taps), best first, lower
    /// score better. `prefix` is letters tapped before; the returned words hold it as typed.
    /// `suffix` is letters tapped after, which need no evidence.
    func scored(touches input: [SwipeStroke], prefix: String = "", suffix: String = "", limit: Int = 6,
                bigramCount: (String) -> Int = { _ in 0 }) -> [(word: String, score: CGFloat)] {
        let touches = input.filter { !$0.points.isEmpty }.enumerated().map { NTTouch(stroke: $1, id: $0) }
        guard !touches.isEmpty else { return [] }
        if touches.count == 1, touches[0].isSimpleTap(keyPitch: keyPitch) { return [] }

        var start = NTTrie.root
        var lowerPrefix = ""
        if !prefix.isEmpty {
            lowerPrefix = prefix.lowercased()
            guard let keys = lexicon.keySequence(of: lowerPrefix) else { return [] }
            for key in keys {
                guard let child = trie.children(of: start).first(where: { Int($0.key) == key }) else { return [] }
                start = child.node
            }
        }
        var tail: [Int] = []
        if !suffix.isEmpty {
            guard let keys = lexicon.keySequence(of: suffix.lowercased()) else { return [] }
            tail = keys
        }

        var search = NTSearch(trie: trie, keyCentres: keyCentres, keyPitch: keyPitch, evidence: evidence(of: touches))
        search.beamWidth = beamWidth
        let lowerSuffix = suffix.lowercased()
        var best: [String: CGFloat] = [:]
        for hit in search.run(from: start, tail: tail) {
            let lower = hit.word.lowercased()
            guard lower.hasPrefix(lowerPrefix), lower.hasSuffix(lowerSuffix) else { continue }
            let prior = max(0.01, min(1, log(1 + Double(hit.count)) / log(1 + Double(trie.maxCount))))
            let context = log(1 + Double(bigramCount(hit.word)))
            let final = hit.score * pow(min(1, prior * (1 + 0.15 * context)), priorWeight)
            let word = prefix.isEmpty ? hit.word : prefix + String(hit.word.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
            let score = CGFloat(-log(max(final, 1e-12)))
            if score < best[word] ?? .infinity { best[word] = score }
        }
        return best.sorted { $0.value < $1.value }.prefix(limit).map { (word: $0.key, score: $0.value) }
    }

    /// The timeline's points, thinned to one per quarter key of travel (a swipe samples far more
    /// densely than a letter needs), with each one's dwell, speed and heading.
    private func evidence(of touches: [NTTouch]) -> NTEvidence {
        let timeline = NTTimeline(touches: touches, boardWidth: boardWidth, keyPitch: keyPitch)
        let byID = Dictionary(uniqueKeysWithValues: touches.map { ($0.id, $0) })
        let speeds = Dictionary(uniqueKeysWithValues: touches.map { ($0.id, $0.speeds(keyPitch: keyPitch)) })
        var kept: [NTPoint] = [], lastKept: [Int: CGPoint] = [:]
        for point in timeline.points {
            let touch = byID[point.touch]!
            let isEnd = point.index == touch.points.count - 1
            if let previous = lastKept[point.touch], !isEnd, SwipePath.distance(previous, point.position) < 0.25 * keyPitch { continue }
            kept.append(point)
            lastKept[point.touch] = point.position
        }
        let heading = kept.map { point -> CGVector? in
            let touch = byID[point.touch]!
            guard touch.points.count > 1 else { return nil }
            let a = touch.points[max(point.index - 1, 0)], b = touch.points[min(point.index + 1, touch.points.count - 1)]
            let length = hypot(b.x - a.x, b.y - a.y)
            return length > 0 ? CGVector(dx: (b.x - a.x) / length, dy: (b.y - a.y) / length) : nil
        }
        var byTouch = [[Int]](repeating: [], count: touches.count)
        for (i, point) in kept.enumerated() { byTouch[point.touch].append(i) }
        return NTEvidence(timeline: timeline, points: kept,
                          dwell: kept.map { byID[$0.touch]!.dwellSeconds(at: $0.index, keyPitch: keyPitch) },
                          speed: kept.map { speeds[$0.touch]![$0.index] }, heading: heading, byTouch: byTouch)
    }
}
