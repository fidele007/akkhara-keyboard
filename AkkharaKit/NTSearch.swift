//
//  NTSearch.swift
//  AkkharaKit
//
//  Nintype's best-first search over trie paths (PathSearch.step / PredPath),
//  reduced to what the recovered notes pin down. A path is a run of trie nodes
//  (letters); each letter is matched to a later point of the shared timeline,
//  doubled on a dwelling point, or skipped. A word's score is the product of
//  multipliers, as in Nintype: letter coverage, trailing coverage, how much of
//  the finger's travel is left unexplained, skips, and the word's prior.
//
//  Unrecovered in the notes (route coverage shape, revisit of keys across
//  fingers, key polygons) are left out or simplified; each is marked ponytail.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// What the search sees of a swipe: thinned timeline points plus per-point facts.
struct NTEvidence {
    let timeline: NTTimeline
    let points: [NTPoint]
    let dwell: [Double]
    let speed: [CGFloat]
    let heading: [CGVector?]
    /// Per finger, the indices into `points` in order.
    let byTouch: [[Int]]
}

struct NTSearch {
    let trie: NTTrie
    let keyCentres: [CGPoint]
    let keyPitch: CGFloat
    let evidence: NTEvidence

    var beamWidth = 64
    nonisolated(unsafe) static var routeRadius: CGFloat = 1.5
    nonisolated(unsafe) static var routePower = 2.0
    /// Letters a path may leave unmatched, as a share of its length (the skip curve is 0.2 at a third).
    var maxSkipShare = 1.0 / 3

    private static let doubleLetter = NTCurve([(0.05, 0), (0.15, 1)])
    private static let notLongEnough = NTCurve([(1, 1), (2, 0.93), (3, 0.85), (3.5, 0.5), (5, 0.3), (10, 0.1)])
    private static let skipChar = NTCurve([(0, 1), (0.1, 0.85), (0.143, 0.75), (0.167, 0.6), (0.2, 0.4), (0.33, 0.2), (0.5, 0.05), (0.6, 0)])

    private struct State {
        var node: Int
        var last: Int           // global index of the last matched point, -1 before the first letter
        var posByTouch: [Int]   // per finger, the last matched point's index, -1 for none
        var logSum: Double
        var letters: Int
        var skipped: Int
        var lastKey: Int?
        var keys: [Int]
        var keyByTouch: [Int]   // per finger, the letter its last matched point stands for, -1 for none
    }

    private func like(_ q: Int, _ key: Int) -> Double {
        ntKeyLikelihood(point: evidence.points[q].position, key: keyCentres[key], keyPitch: keyPitch,
                        heading: evidence.heading[q], speed: evidence.speed[q])
    }

    /// Words reachable from `start`, best first. `tail` keys must follow the matched letters
    /// (a suffix tapped after the swipe); they need no evidence.
    func run(from start: Int, tail: [Int] = [], maxLetters: Int = 24) -> [(word: String, count: Int, score: Double)] {
        let points = evidence.points
        guard !points.isEmpty else { return [] }
        let timeline = evidence.timeline
        let byTouch = evidence.byTouch
        var beam = [State(node: start, last: -1, posByTouch: Array(repeating: -1, count: byTouch.count), logSum: 0,
                          letters: 0, skipped: 0, lastKey: nil, keys: [],
                          keyByTouch: Array(repeating: -1, count: byTouch.count))]
        var found: [String: (count: Int, score: Double)] = [:]

        for _ in 0 ..< maxLetters {
            var next: [State] = []
            for state in beam {
                let last = state.last >= 0 ? points[state.last] : nil
                for child in trie.children(of: state.node) where keyCentres.indices.contains(Int(child.key)) {
                    let key = Int(child.key)
                    var options: [(q: Int, factor: Double, skipped: Bool)] = []
                    // Matched to a later point of any finger (each finger moves forward only).
                    var matched: [(q: Int, factor: Double)] = []
                    let from = state.keys.last.map { keyCentres[$0] }
                    for (t, list) in byTouch.enumerated() {
                        let begin = list.firstIndex { $0 > state.posByTouch[t] } ?? list.count
                        // Points this finger passed since its last match should lie along the segment
                        // from the last letter to this one.
                        var passed = 0.0, passedCount = 0
                        for k in begin ..< list.count {
                            let q = list[k]
                            if k > begin {
                                passed += segmentCoverage(points[list[k - 1]].position, from, keyCentres[key]); passedCount += 1
                            }
                            let link: Double
                            if let last {
                                if points[q].softIndex > last.softIndex + 5 { break }
                                link = timeline.linkWeight(from: last, to: points[q])
                            } else {
                                if points[q].softIndex > points[0].softIndex + 1 { break }
                                link = 1
                            }
                            let between = passedCount == 0 ? 1 : passed / Double(passedCount)
                            let factor = link * like(q, key) * (0.25 + 0.75 * between)
                            if factor > 0.02 { matched.append((q, factor)) }
                        }
                    }
                    matched.sort { $0.factor > $1.factor }
                    options += matched.prefix(2).map { ($0.q, $0.factor, false) }
                    // A doubled letter rides the point the finger lingered on.
                    if state.last >= 0, state.lastKey == key {
                        let factor = Self.doubleLetter(evidence.dwell[state.last]) * like(state.last, key)
                        if factor > 0.02 { options.append((state.last, factor, false)) }
                    }
                    // A letter the finger cut past: only a key it came near, worth less the farther it stayed.
                    if let last, Double(state.skipped + 1) <= maxSkipShare * Double(state.letters + 1) {
                        var nearest = 0.0
                        for q in state.last ..< points.count {
                            if points[q].softIndex > last.softIndex + 3 { break }
                            nearest = max(nearest, like(q, key))
                        }
                        if nearest > 0.1 { options.append((state.last, 0.45 * min(1, nearest / 0.5), true)) }
                    }
                    for option in options {
                        var positions = state.posByTouch, keyOf = state.keyByTouch
                        let touch = points[option.q].touch
                        if option.q > positions[touch] { positions[touch] = option.q; keyOf[touch] = key }
                        next.append(State(node: Int(child.node), last: option.q, posByTouch: positions,
                                          logSum: state.logSum + log(option.factor), letters: state.letters + 1,
                                          skipped: state.skipped + (option.skipped ? 1 : 0), lastKey: key, keys: state.keys + [key], keyByTouch: keyOf))
                    }
                }
            }
            next.sort { $0.logSum > $1.logSum }
            // The same trie node reached at the same point is one state: only its best way there counts.
            var seen = Set<[Int]>()
            beam = []
            for state in next where seen.insert([state.node, state.last, state.skipped]).inserted {
                beam.append(state)
                if beam.count == beamWidth { break }
            }
            if beam.isEmpty { break }
            for state in beam {
                var node: Int? = state.node
                for key in tail { node = node.flatMap { n in trie.children(of: n).first { Int($0.key) == key }?.node } }
                guard let end = node else { continue }
                let words = trie.words(at: end)
                guard !words.isEmpty, let score = finish(state) else { continue }
                for entry in words where score > (found[entry.word]?.score ?? 0) { found[entry.word] = (entry.count, score) }
            }
        }
        return found.map { (word: $0.key, count: $0.value.count, score: $0.value.score) }.sorted { $0.score > $1.score }
    }

    /// The path-only multiplier of a finished letter run (the word prior is the caller's).
    private func finish(_ state: State) -> Double? {
        guard state.letters > 0, state.last >= 0, let key = state.lastKey else { return nil }
        let points = evidence.points
        let coverage = exp(state.logSum / Double(state.letters))
        // Each finger lifts on the last letter it matched: its points after that match should sit there,
        // and a finger that matched no letter at all left its whole stroke unexplained.
        var tails = 1.0
        for (t, list) in evidence.byTouch.enumerated() {
            guard state.posByTouch[t] >= 0 else { tails *= 0.2; continue }
            let after = list.filter { $0 > state.posByTouch[t] }
            if after.isEmpty { continue }
            let cover = after.map { like($0, state.keyByTouch[t]) }.reduce(0, +) / Double(after.count)
            tails *= 0.05 + 0.95 * cover
        }
        let list = evidence.byTouch[points[state.last].touch]
        let deficit = (list.last.map { points[$0].softIndex } ?? 0) - points[state.last].softIndex
        let skipMult = Self.skipChar(Double(state.skipped) / Double(state.letters))
        // Route coverage: every point the finger left should lie along the word's key path, or the
        // word leaves part of the swipe unexplained (a short word that matches only its ends).
        // ponytail: key-shaped likelihood along the centre line, radius 1.5 pitches; the notes' coverage shape is unrecovered.
        let route = routeCoverage(of: state.keys)
        guard route >= 0.3 else { return nil }
        let score = coverage * tails * Self.notLongEnough(deficit) * skipMult * pow(route, Self.routePower)
        return score > 0 ? score : nil
    }

    /// How well a point sits on the segment `from` -> `to` (`from` nil: on `to` itself), 0 ... 1.
    private func segmentCoverage(_ point: CGPoint, _ from: CGPoint?, _ to: CGPoint) -> Double {
        let radius = Self.routeRadius * keyPitch
        let d = from.map { distance(from: point, toSegment: $0, to) } ?? SwipePath.distance(point, to)
        return Double(max(0, (radius - d) / radius))
    }

    private func routeCoverage(of keys: [Int]) -> Double {
        let path = keys.map { keyCentres[$0] }
        let radius = Self.routeRadius * keyPitch
        var total = 0.0
        for point in evidence.points {
            var nearest = CGFloat.greatestFiniteMagnitude
            if path.count == 1 { nearest = SwipePath.distance(point.position, path[0]) }
            for (a, b) in zip(path, path.dropFirst()) { nearest = min(nearest, distance(from: point.position, toSegment: a, b)) }
            total += Double(max(0, (radius - nearest) / radius))
        }
        return total / Double(evidence.points.count)
    }

    private func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, length2 = dx * dx + dy * dy
        guard length2 > 0 else { return SwipePath.distance(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length2))
        return SwipePath.distance(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}
