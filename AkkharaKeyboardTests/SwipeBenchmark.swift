import CoreGraphics
import Foundation
import SQLite3

/// Multi-finger swipe benchmark: simulated two-finger input over the shipped
/// Khmer lexicon on the real NiDA geometry, decoded by competing strategies.
///
/// No XCTest here, so a plain command-line runner can call it as well as the
/// test wrapper. Everything is deterministic (seeded) so runs are comparable.
enum SwipeBenchmark {

    struct Config {
        let name: String
        /// nil = legacy: merge strokes into one path (cut where the next
        /// finger lands) and force tapped keys, exactly as the keyboard does.
        let options: SwipeMultiOptions?
        /// Decode with NintypeDecoder (every touch on one timeline) instead of the Current decoder.
        var nintype = false
    }

    /// The strategies compared. Variants tried and rejected on this benchmark
    /// (key-hit curve, back-travel order penalty, tap position) are recorded in
    /// research/nintype-two-finger-notes.md rather than kept as dead code.
    static let configs: [Config] = {
        var hard = SwipeMultiOptions(); hard.softTaps = false
        return [
            Config(name: "legacy merge", options: nil),
            Config(name: "stroke DP", options: hard),
            Config(name: "stroke DP+soft taps", options: SwipeMultiOptions()),
        ]
    }()

    /// The Current engine's best strategy against the Nintype-style engine, for the old-vs-new report.
    static let engineConfigs = [configs[2], Config(name: "Nintype-style", options: nil, nintype: true)]

    // MARK: - Scenarios

    enum Scenario: CaseIterable {
        case single
        case twoSeparate, twoOverlap150, twoOverlap300, threeOverlap150
        /// Right thumb swipes the first letters, left swipes the next while the right is still lifting, then the right taps the next letter and the left the last ("important": impo, rta, n, t).
        case swipeSwipeTapTap
        case tapExact, tapMistap
        /// One finger swipes all but the last letter, a second finger then taps it (lookin + g).
        case closingTap
        /// Two letters typed first, the rest swiped by two fingers 150 ms apart (how English is usually swiped).
        case prefixOverlap150
        /// One finger the way people swipe: corners cut, a steady offset (lower than the
        /// centres), and an overshoot past the last key, with only light jitter.
        case human
        /// One finger with real-hand kinematics: a short rest on touch-down and before lift, a smooth path
        /// through aim points near each key that slows at corners, Fitts-like timing between keys, 120 Hz.
        case kinematic
        /// The same hands on two thumbs: the first thumb swipes the first half, the second starts the rest
        /// 120 ms before the first lifts.
        case kinematicTwo
        /// swipeSwipeTapTap with real hands: two kinematic swipes overlapping 100 ms, then two taps that
        /// rest on their keys (a landing, ~0.1 s) instead of one-sample points.
        case kinematicSwipeSwipeTapTap

        var name: String {
            switch self {
            case .single: return "1 finger (regression)"
            case .twoSeparate: return "2 fingers, 50ms gap"
            case .twoOverlap150: return "2 fingers, 150ms overlap"
            case .twoOverlap300: return "2 fingers, 300ms overlap"
            case .threeOverlap150: return "3 strokes, 150ms overlap"
            case .swipeSwipeTapTap: return "swipe, swipe, tap, tap"
            case .tapExact: return "swipe + exact tap"
            case .tapMistap: return "swipe + tap (30% off-key)"
            case .closingTap: return "swipe all but last letter, tap it"
            case .prefixOverlap150: return "2 letters typed, 2 fingers swipe rest"
            case .human: return "1 finger, human-like"
            case .kinematic: return "1 finger, real-hand timing"
            case .kinematicTwo: return "2 thumbs, real-hand timing"
            case .kinematicSwipeSwipeTapTap: return "swipe, swipe, tap, tap, real-hand timing"
            }
        }
        var minKeys: Int { self == .threeOverlap150 ? 6 : (self == .prefixOverlap150 || self == .swipeSwipeTapTap || self == .kinematicSwipeSwipeTapTap ? 7 : (self == .single ? 1 : (self == .human || self == .kinematic ? 2 : 4))) }
        /// Letters typed before the swipe.
        var typed: Int { self == .prefixOverlap150 ? 2 : 0 }
    }

    /// Finger jitter as a fraction of key pitch (the existing accuracy test uses 0.25).
    nonisolated(unsafe) static var noise: CGFloat = 0.25
    /// Chance the second finger's tap lands on a neighbouring key.
    nonisolated(unsafe) static var mistapRate = 0.3
    static let secondsPerKey = 0.11
    static let frame = 1.0 / 60

    // MARK: - Setup

    struct World {
        let language: KeyboardLanguage
        let decoder: SwipeDecoder
        let sample: [[Int]]      // key sequences of the test words
        let words: [String]
    }

    static func loadWorld(databasePath: String, language: KeyboardLanguage = .khmer, stride step: Int = 8) -> World? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(databasePath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_close(db) }
        let grid = KeyboardLayouts.grid(language: language, page: .normal)
        var lexicon = SwipeLexicon(grid: grid)
        var ranked: [String] = []
        var stmt: OpaquePointer?
        let sql = "SELECT keyword, count FROM ngram WHERE gram = 1 AND lang = \(language == .khmer ? 0 : 1) AND keyword != '<s>' ORDER BY count DESC"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let raw = sqlite3_column_text(stmt, 0) else { continue }
            let word = String(cString: raw)
            lexicon.insert(word: word, count: Int(sqlite3_column_int(stmt, 1)))
            if ranked.count < 4000, lexicon.keySequence(of: word) != nil { ranked.append(word) }
        }
        sqlite3_finalize(stmt)
        let decoder = SwipeDecoder(lexicon: lexicon, keyCentres: realCentres(grid, size: CGSize(width: 402, height: language == .khmer ? 244 : 216)))
        let picked = Swift.stride(from: 0, to: ranked.count, by: step).map { ranked[$0] }
        return World(language: language, decoder: decoder, sample: picked.map { lexicon.keySequence(of: $0)! }, words: picked)
    }

    static func realCentres(_ grid: KeyboardGrid, size: CGSize) -> [CGPoint] {
        var centres: [CGPoint] = []
        let rowHeight = size.height / CGFloat(grid.count)
        for (rowIndex, row) in grid.enumerated() {
            let total = row.reduce(0) { $0 + $1.width }
            var x = size.width * (max(0, 100 - total) / 100) / 2
            let y = CGFloat(rowIndex) * rowHeight + rowHeight / 2
            for key in row {
                let width = size.width * (key.width / 100)
                if SwipeLexicon.isCharacterKey(key) { centres.append(CGPoint(x: x + width / 2, y: y)) }
                x += width
            }
        }
        return centres
    }

    // MARK: - Simulation

    struct Jitter {
        var state: UInt64
        mutating func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (CGFloat((state >> 33) % 10_000) / 10_000 - 0.5) * 2
        }
        mutating func unit() -> Double { Double(next() + 1) / 2 }
    }

    /// A finger moving through `keys` at a steady pace from `start`, sampled at 60 Hz.
    static func stroke(through keys: ArraySlice<Int>, centres: [CGPoint], start: Double,
                       pitch: CGFloat, noise: CGFloat, jitter: inout Jitter) -> SwipeStroke {
        let nodes = keys.map { centres[$0] }
        guard nodes.count > 1 else {
            let p = nodes[0]
            return SwipeStroke(points: [CGPoint(x: p.x + jitter.next() * noise * pitch, y: p.y + jitter.next() * noise * pitch)], times: [start])
        }
        let duration = Double(nodes.count - 1) * secondsPerKey
        var points: [CGPoint] = [], times: [Double] = []
        var t = 0.0
        while t <= duration + 1e-9 {
            let position = t / secondsPerKey
            let index = min(Int(position), nodes.count - 2)
            let f = CGFloat(position - Double(index))
            let p = CGPoint(x: nodes[index].x + (nodes[index + 1].x - nodes[index].x) * f,
                            y: nodes[index].y + (nodes[index + 1].y - nodes[index].y) * f)
            points.append(CGPoint(x: p.x + jitter.next() * noise * pitch, y: p.y + jitter.next() * noise * pitch))
            times.append(start + t)
            t += frame
        }
        return SwipeStroke(points: points, times: times)
    }

    /// See `Scenario.human`.
    static func humanStroke(_ keys: [Int], centres: [CGPoint], pitch: CGFloat, jitter: inout Jitter) -> SwipeStroke {
        var unused = jitter
        let line = stroke(through: keys[...], centres: centres, start: 0, pitch: pitch, noise: 0, jitter: &unused)
        let raw = line.points, n = raw.count
        // A moving average over ~0.1 s cuts corners; the window shrinks at the ends so they stay put.
        var points = (0 ..< n).map { i -> CGPoint in
            let r = min(3, i, n - 1 - i)
            let window = raw[(i - r) ... (i + r)]
            return CGPoint(x: window.map(\.x).reduce(0, +) / CGFloat(window.count),
                           y: window.map(\.y).reduce(0, +) / CGFloat(window.count))
        }
        var times = line.times
        if n > 1 {
            let a = raw[n - 2], b = raw[n - 1]
            let d = max(SwipePath.distance(a, b), 0.001)
            for k in 1 ... 3 {
                let step = CGFloat(k) * 0.1 * pitch / d
                points.append(CGPoint(x: b.x + (b.x - a.x) * step, y: b.y + (b.y - a.y) * step))
                times.append((times.last ?? 0) + frame)
            }
        }
        let dx = jitter.next() * 0.2 * pitch, dy = (0.1 + jitter.next() * 0.15) * pitch
        points = points.map { CGPoint(x: $0.x + dx + jitter.next() * 0.08 * pitch, y: $0.y + dy + jitter.next() * 0.08 * pitch) }
        return SwipeStroke(points: points, times: times)
    }

    /// See `Scenario.kinematic`: cubic Hermite through aim points, velocity at a key along the chord of its
    /// neighbours scaled by cos(turn / 2) (a finger slows at corners), zero at both ends.
    static func kinematicStroke(_ keys: ArraySlice<Int>, centres: [CGPoint], pitch: CGFloat, start: Double, jitter: inout Jitter) -> SwipeStroke {
        let bias = CGPoint(x: jitter.next() * 0.1 * pitch, y: (0.08 + jitter.next() * 0.08) * pitch)
        var nodes = keys.map { k -> CGPoint in
            CGPoint(x: centres[k].x + bias.x + jitter.next() * 0.15 * pitch, y: centres[k].y + bias.y + jitter.next() * 0.12 * pitch)
        }
        // A doubled letter is one aim point with a pause.
        var pauses = [Double](repeating: 0, count: nodes.count)
        var i = 1, k = keys.startIndex + 1
        while k < keys.endIndex {
            if keys[k] == keys[k - 1] { nodes.remove(at: i); pauses.remove(at: i); pauses[i - 1] += 0.13 } else { i += 1 }
            k += 1
        }
        let rate = 1.0 / 120
        var points: [CGPoint] = [], times: [Double] = []
        var t = start
        func emit(_ p: CGPoint) { points.append(CGPoint(x: p.x + jitter.next() * 0.008 * pitch, y: p.y + jitter.next() * 0.008 * pitch)); times.append(t); t += rate }
        let rest0 = 0.07 + jitter.unit() * 0.04
        for _ in 0 ..< Int(rest0 / rate) { emit(nodes[0]) }
        if nodes.count == 1 {
            for _ in 0 ..< Int(0.05 / rate) { emit(nodes[0]) }
            return SwipeStroke(points: points, times: times)
        }
        let durations = (0 ..< nodes.count - 1).map { j -> Double in
            let d = Double(SwipePath.distance(nodes[j], nodes[j + 1]) / pitch)
            return 0.075 + 0.055 * log2(1 + d)
        }
        let velocity = (0 ..< nodes.count).map { j -> CGVector in
            guard j > 0, j < nodes.count - 1, pauses[j] == 0 else { return .zero }
            let a = nodes[j - 1], b = nodes[j], c = nodes[j + 1]
            let u1 = CGVector(dx: b.x - a.x, dy: b.y - a.y), u2 = CGVector(dx: c.x - b.x, dy: c.y - b.y)
            let l1 = max(hypot(u1.dx, u1.dy), 0.001), l2 = max(hypot(u2.dx, u2.dy), 0.001)
            let cosTurn = (u1.dx * u2.dx + u1.dy * u2.dy) / (l1 * l2)
            let g = max(0, sqrt((1 + cosTurn) / 2))
            let T = durations[j - 1] + durations[j]
            return CGVector(dx: (c.x - a.x) / CGFloat(T) * g, dy: (c.y - a.y) / CGFloat(T) * g)
        }
        for j in 0 ..< nodes.count - 1 {
            let T = durations[j], p0 = nodes[j], p1 = nodes[j + 1], v0 = velocity[j], v1 = velocity[j + 1]
            var tau = 0.0
            while tau < T {
                let s = tau / T, s2 = s * s, s3 = s2 * s
                let h00 = 2 * s3 - 3 * s2 + 1, h10 = s3 - 2 * s2 + s, h01 = -2 * s3 + 3 * s2, h11 = s3 - s2
                let x = CGFloat(h00) * p0.x + CGFloat(h10 * T) * v0.dx + CGFloat(h01) * p1.x + CGFloat(h11 * T) * v1.dx
                let y = CGFloat(h00) * p0.y + CGFloat(h10 * T) * v0.dy + CGFloat(h01) * p1.y + CGFloat(h11 * T) * v1.dy
                emit(CGPoint(x: x, y: y))
                tau += rate
            }
            for _ in 0 ..< Int(pauses[j + 1] / rate) { emit(p1) }
        }
        let rest1 = 0.05 + jitter.unit() * 0.04
        for _ in 0 ..< max(1, Int(rest1 / rate)) { emit(nodes[nodes.count - 1]) }
        return SwipeStroke(points: points, times: times)
    }

    static func simulate(_ scenario: Scenario, keys: [Int], decoder: SwipeDecoder, seed: UInt64) -> [SwipeStroke] {
        var jitter = Jitter(state: seed)
        let centres = decoder.keyCentres, pitch = decoder.keyPitch
        let noise = Self.noise
        func go(_ slice: ArraySlice<Int>, _ start: Double) -> SwipeStroke {
            stroke(through: slice, centres: centres, start: start, pitch: pitch, noise: noise, jitter: &jitter)
        }
        let n = keys.count
        switch scenario {
        case .single:
            return [go(keys[...], 0)]
        case .human:
            return [humanStroke(keys, centres: centres, pitch: pitch, jitter: &jitter)]
        case .kinematic:
            return [kinematicStroke(keys[...], centres: centres, pitch: pitch, start: 0, jitter: &jitter)]
        case .kinematicTwo:
            let split = max(1, min(n - 1, n / 2))
            let first = kinematicStroke(keys[..<split], centres: centres, pitch: pitch, start: 0, jitter: &jitter)
            let second = kinematicStroke(keys[split...], centres: centres, pitch: pitch, start: (first.times.last ?? 0) - 0.12, jitter: &jitter)
            return [first, second]
        case .twoSeparate, .twoOverlap150, .twoOverlap300:
            let overlap = scenario == .twoOverlap150 ? 0.15 : (scenario == .twoOverlap300 ? 0.30 : -0.05)
            let split = 2 + Int(jitter.unit() * Double(n - 3))           // 2 ... n-2 keys on the first finger
            let first = go(keys[..<min(split, n - 1)], 0)
            let end = first.times.last ?? 0
            return [first, go(keys[min(split, n - 1)...], max(0.04, end - overlap))]
        case .swipeSwipeTapTap:
            let cut = max(2, (n - 2) / 2)
            let first = go(keys[..<cut], 0)
            let second = go(keys[cut ..< (n - 2)], max(0.04, (first.times.last ?? 0) - 0.1))
            func tap(_ key: Int, at time: Double) -> SwipeStroke {
                let p = centres[key]
                return SwipeStroke(points: [CGPoint(x: p.x + jitter.next() * 0.2 * pitch, y: p.y + jitter.next() * 0.2 * pitch)], times: [time])
            }
            let end = second.times.last ?? 0
            return [first, second, tap(keys[n - 2], at: end - 0.05 + jitter.unit() * 0.1), tap(keys[n - 1], at: end + 0.1 + jitter.unit() * 0.1)]
        case .kinematicSwipeSwipeTapTap:
            let cut = max(2, (n - 2) / 2)
            func k(_ slice: ArraySlice<Int>, _ start: Double) -> SwipeStroke {
                kinematicStroke(slice, centres: centres, pitch: pitch, start: start, jitter: &jitter)
            }
            let first = k(keys[..<cut], 0)
            let second = k(keys[cut ..< (n - 2)], max(0.04, (first.times.last ?? 0) - 0.1))
            let end = second.times.last ?? 0
            return [first, second, k(keys[(n - 2) ..< (n - 1)], end - 0.05 + jitter.unit() * 0.1), k(keys[(n - 1)...], end + 0.15 + jitter.unit() * 0.1)]
        case .threeOverlap150:
            let a = n / 3, b = 2 * n / 3
            let s1 = go(keys[..<a], 0)
            let s2 = go(keys[a ..< b], max(0.04, (s1.times.last ?? 0) - 0.15))
            // Fingers land in order even when a stroke is shorter than the overlap.
            let s3 = go(keys[b...], max((s2.times.first ?? 0) + 0.04, (s2.times.last ?? 0) - 0.15))
            return [s1, s2, s3]
        case .prefixOverlap150:
            let rest = Array(keys.dropFirst(scenario.typed))
            let split = 2 + Int(jitter.unit() * Double(rest.count - 3))
            let first = go(rest[..<min(split, rest.count - 1)], 0)
            return [first, go(rest[min(split, rest.count - 1)...], max(0.04, (first.times.last ?? 0) - 0.15))]
        case .closingTap:
            let swipe = go(keys[..<(n - 1)], 0)
            let p = centres[keys[n - 1]]
            let tap = SwipeStroke(points: [CGPoint(x: p.x + jitter.next() * 0.2 * pitch, y: p.y + jitter.next() * 0.2 * pitch)],
                                  times: [(swipe.times.last ?? 0) + 0.12])
            return [swipe, tap]
        case .tapExact, .tapMistap:
            let swipe = go(keys[...], 0)
            let position = 1 + Int(jitter.unit() * Double(n - 2))        // an interior letter
            var key = keys[position]
            if scenario == .tapMistap, jitter.unit() < mistapRate {
                key = decoder.nearestKeys(to: centres[keys[position]], count: 2).first { $0 != keys[position] } ?? key
            }
            let p = centres[key]
            let tap = SwipeStroke(points: [CGPoint(x: p.x + jitter.next() * 0.2 * pitch, y: p.y + jitter.next() * 0.2 * pitch)],
                                  times: [Double(position) * secondsPerKey])
            return [swipe, tap]
        }
    }

    // MARK: - Decoding strategies

    /// What the keyboard does today: one merged path, taps forced into the word.
    static func legacyDecode(_ strokes: [SwipeStroke], decoder: SwipeDecoder, prefix: String = "", limit: Int) -> [String] {
        let pitch = decoder.keyPitch
        let ordered = strokes.sorted { ($0.times.first ?? 0) < ($1.times.first ?? 0) }
        let isTap: (SwipeStroke) -> Bool = { SwipePath.length(of: $0.points) < pitch / 2 }
        let swipes = ordered.filter { !isTap($0) }
        let taps = ordered.filter(isTap).compactMap(\.points.first)
        var path: [CGPoint] = []
        for (i, s) in swipes.enumerated() {
            let cutoff = i + 1 < swipes.count ? (swipes[i + 1].times.first ?? .infinity) : .infinity
            for (p, t) in zip(s.points, s.times) where t < cutoff { path.append(p) }
        }
        return decoder.decode(path: path, prefix: prefix, forced: taps, limit: limit)
    }

    static func decode(_ config: Config, _ strokes: [SwipeStroke], decoder: SwipeDecoder, nintype: NintypeDecoder? = nil,
                       prefix: String = "", limit: Int = 3) -> [String] {
        if config.nintype, let nintype { return nintype.scored(touches: strokes, prefix: prefix, limit: limit).map(\.word) }
        guard let options = config.options else { return legacyDecode(strokes, decoder: decoder, prefix: prefix, limit: limit) }
        return decoder.scoredStrokes(strokes, prefix: prefix, options: options, limit: limit).map(\.word)
    }

    // MARK: - Run

    struct Result { var top1 = 0, top3 = 0, total = 0, seconds = 0.0 }

    static func run(world: World, scenarios: [Scenario] = Scenario.allCases.filter { $0 != .prefixOverlap150 },
                    configs: [Config] = SwipeBenchmark.configs, limitWords: Int? = nil,
                    log: (String) -> Void = { print($0) }) -> [[Result]] {
        var table: [[Result]] = []
        // The trie is built once per run, not per decode.
        let nintype = configs.contains { $0.nintype } ? NintypeDecoder(lexicon: world.decoder.lexicon, keyCentres: world.decoder.keyCentres) : nil
        for scenario in scenarios {
            var row = Array(repeating: Result(), count: configs.count)
            var seed: UInt64 = 20261106
            let eligible = world.sample.indices.filter { world.sample[$0].count >= scenario.minKeys }.prefix(limitWords ?? .max)
            for index in eligible {
                seed &+= 7919
                let strokes = simulate(scenario, keys: world.sample[index], decoder: world.decoder, seed: seed)
                for (c, config) in configs.enumerated() {
                    let began = Date()
                    let prefix = String(world.words[index].unicodeScalars.prefix(scenario.typed))
                    let out = decode(config, strokes, decoder: world.decoder, nintype: nintype, prefix: prefix)
                    row[c].seconds += Date().timeIntervalSince(began)
                    row[c].total += 1
                    if out.first == world.words[index] { row[c].top1 += 1 }
                    if out.contains(world.words[index]) { row[c].top3 += 1 }
                }
            }
            table.append(row)
            log("--- \(scenario.name)  n=\(row[0].total)")
            for (c, config) in configs.enumerated() {
                let r = row[c]
                log(String(format: "  %-20@  top-1 %5.1f%%  top-3 %5.1f%%   %6.1f ms/decode", config.name as NSString,
                           100 * Double(r.top1) / Double(max(r.total, 1)),
                           100 * Double(r.top3) / Double(max(r.total, 1)),
                           1000 * r.seconds / Double(max(r.total, 1))))
            }
        }
        return table
    }
}
