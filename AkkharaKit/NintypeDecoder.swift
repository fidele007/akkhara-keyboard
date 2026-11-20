//
//  NintypeDecoder.swift
//  AkkharaKit
//
//  The Nintype engine, ported from NinKeyboard 1.9993 (iOS, arm64) with the Android libgl2jni.so
//  as a cross-check (research/nintype-port-spec.md, research/nintype-port-ledger.tsv). Every touch
//  of one word is replayed the way Nintype receives it: record() on down and on each move cut into
//  4 px steps, update() on a 60 Hz frame clock, markReleased() on lift; then PathSearch decodes
//  the word. Chosen in Developer settings ("Swipe engine"); same result shape as SwipeDecoder.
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
    let trie: NinTrie
    let board: NinBoard
    var params = NinSearchParams()
    /// Nintype's learned autospace factor; nil keeps it at 1 (tests, benchmarks).
    var autospace: NinAutospace?

    /// `density`: screen pixels per point (UIScreen scale on iOS, display density on Android);
    /// Nintype's pixel constants (44 px radius, 4 px steps, 900 px/s) are device pixels.
    init(lexicon: SwipeLexicon, keyCentres: [CGPoint], trie: NinTrie? = nil, density: CGFloat = 3, uiScale: CGFloat = 1) {
        self.lexicon = lexicon
        self.keyCentres = keyCentres
        self.trie = trie ?? NinTrie(entries: lexicon.entries)
        board = NinBoard(keyCentres: keyCentres, density: density, uiScale: uiScale)
        params.vowelKeys = Set(["a", "e", "i", "o", "u"].compactMap { lexicon.charToKey[$0] })
    }

    /// Ranked words for every touch of one word (swipes and one-point taps), best first, lower
    /// score better. `prefix`: letters already typed before (the search starts at their trie node);
    /// `suffix`: letters tapped after (words must end with them).
    func scored(touches input: [SwipeStroke], prefix: String = "", suffix: String = "", limit: Int = 6,
                bigramCount: (String) -> Int = { _ in 0 }) -> [(word: String, score: CGFloat)] {
        let strokes = input.filter { !$0.points.isEmpty }.sorted { ($0.times.first ?? 0) < ($1.times.first ?? 0) }
        guard !strokes.isEmpty else { return [] }
        let touches = NintypeDecoder.replay(strokes, board: board)
        if touches.count == 1, touches[0].points.count <= 1, touches[0].isSimpleTap() { return [] }
        var prefixKeys: [Int] = []
        if !prefix.isEmpty {
            guard let keys = lexicon.keySequence(of: prefix.lowercased()) else { return [] }
            prefixKeys = keys
        }
        var suffixKeys: [Int] = []
        if !suffix.isEmpty {
            guard let keys = lexicon.keySequence(of: suffix.lowercased()) else { return [] }
            suffixKeys = keys
        }
        let found = withoutActuallyEscaping(bigramCount) { lookup -> [(String, Float)] in
            // The search asks about each candidate ~20 times; the caller's lookup is a database query.
            var counted: [String: Int] = [:]
            let count: (String) -> Int = { word in
                if let n = counted[word] { return n }
                let n = lookup(word)
                counted[word] = n
                return n
            }
            func search(_ ts: [NinTouch], prefix: [Int], suffix: [Int], bigram: Bool) -> [NinPath] {
                let s = NinSearch(board: board, trie: trie, touches: ts, params: params)
                s.prefixKeys = prefix
                s.suffixKeys = suffix
                if bigram { s.bigramCount = count }
                defer { s.bigramCount = { _ in 0 } }
                return s.run(limit: max(limit, 9))
            }
            var results = search(touches, prefix: prefixKeys, suffix: suffixKeys, bigram: true).map { ($0.word, $0.final) }
            // MooMergeBuffer::update 2b: a timing gap that stands out splits the touches into two words.
            let f = autospace?.factor() ?? 1
            if params.autospaceSplitting,
               let split = NintypeDecoder.autospaceSplit(touches, board: board, delay: params.autospaceDelay, learned: f) {
                let a = search(Array(touches[..<split.index]), prefix: prefixKeys, suffix: [], bigram: true)
                let b = search(Array(touches[split.index...]), prefix: [], suffix: suffixKeys, bigram: false)
                let splits = NintypeDecoder.mergeFromSpaceSplitters(a, b, weight: split.eagerness)
                results += splits
                results.sort { $0.1 > $1.1 }
                // AutospaceModule::onDetectEarlySplit: the split won, so splits come sooner for a while.
                if let top = results.first?.0, splits.contains(where: { $0.0 == top }) {
                    autospace?.earlySplit(gap: split.gap, delay: params.autospaceDelay)
                }
            }
            return results
        }
        var out: [(word: String, score: CGFloat)] = []
        var seen = Set<String>()
        for (found, final) in found {
            var word = found
            if !prefix.isEmpty, word.lowercased().hasPrefix(prefix.lowercased()) {
                word = prefix + String(word.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
            }
            guard seen.insert(word).inserted else { continue }
            out.append((word: word, score: CGFloat(-log(max(Double(final), 1e-12)))))
            if out.count == limit { break }
        }
        return out
    }

    // MARK: - autospace split (PathSearch::getStatsForTimedAutospace, AutospaceModule::syncAutospaceStatsPostSearch,
    // AutospaceSplitoffStats::shouldSplit, PathResult::mergeFromSpaceSplitters)

    static let reductionCurve = NinCurve([(0.3, 0.05), (0.7, 0.023), (1.2, 0.01), (1.5, 0)])
    static let eagerOneRival = NinCurve([(0.5, 0.1), (0.6, 0.2), (0.7, 0.5), (0.8, 0.78), (0.9, 0.94), (1, 1.1)])
    static let eagerNoRival = NinCurve([(0.5, 0.1), (0.6, 0.3), (0.7, 0.7), (0.8, 0.9), (0.9, 1), (1, 1.25)])

    /// Where (touch index into the start-ordered list) and how eagerly the touches split into two words;
    /// nil unless the eagerness clears shouldSplit's 0.36. `delay`: the autospace time setting (s); `learned`:
    /// Nintype's learned factor (NinAutospace). `gap`: the pause the split is at.
    static func autospaceSplit(_ touches: [NinTouch], board: NinBoard, delay T: Float, learned f: Float = 1) -> (index: Int, eagerness: Float, gap: Float)? {
        guard touches.count >= 2 else { return nil }
        let order = touches.indices.sorted { touches[$0].start < touches[$1].start }
        var gaps: [(Int, Float)] = []     // touch position -> gap (weight 0.01 once a longer-than-T gap follows)
        var lastEnd = touches[order[0]].end, lastPos = touches[order[0]].current
        var best: Float = -1, bestAt = -1, startDist: Float = 0, pointsAfter = 0
        var twoFingers = false    // two contacts down at once: its lift-and-land gaps are not word breaks
        for (pos, i) in order.enumerated().dropFirst() {
            let t = touches[i]
            if t.start < lastEnd { twoFingers = true }
            if lastEnd + 0.01 < t.start {
                let gap = Float(t.start - lastEnd)
                if T < gap { for j in gaps.indices { gaps[j].1 = 0.01 } }
                gaps.append((pos, gap))
                if best < gap || T < gap {
                    best = gap; bestAt = pos
                    startDist = board.unitDist(t.startPos, lastPos)
                    pointsAfter = order[pos...].reduce(0) { $0 + touches[$1].points.count }
                }
            }
            if lastEnd < t.end { lastEnd = t.end; lastPos = t.current }
        }
        guard bestAt > 0, best > 0.04 else { return nil }   // syncAutospaceStatsPostSearch: gap above 0.04 s
        var rivals = 0
        for (pos, gap) in gaps where pos != bestAt && gap / best > 0.7 { rivals += 1 }
        var r = reductionCurve(startDist)
        if pointsAfter == 1, startDist < 0.45 { r += 0.05 }
        r *= T * 4
        let x = (best - r) / (f * T)
        let eagerness: Float = rivals == 1 ? eagerOneRival(x) : rivals == 0 ? eagerNoRival(x) : 0
        // Two-finger swipes split only on a clear pause (0.9 vs 0.36), and never boost the pair past a single word.
        guard eagerness > (twoFingers ? 0.9 : 0.36) else { return nil }
        // replay() hands the touches over in start order, so the position is also the split index
        return (bestAt, twoFingers ? min(eagerness, 1) : eagerness, best)
    }

    /// The first part's top word joined with each of the second part's top three, scored by their mean times
    /// the split weight.
    static func mergeFromSpaceSplitters(_ a: [NinPath], _ b: [NinPath], weight: Float) -> [(String, Float)] {
        guard let first = a.first else { return [] }
        return b.prefix(3).map { (first.word + " " + $0.word, (first.final + $0.final) * 0.5 * weight) }
    }

    // MARK: - replay (Moopad::handleMooTouch + the frame loop)

    static func replay(_ strokes: [SwipeStroke], board: NinBoard) -> [NinTouch] {
        let d = CGFloat(board.density)
        struct Ev { let t: Double; let touch: Int; let kind: Int; let p: CGPoint }   // 0 down, 1 move, 2 up
        var events: [Ev] = []
        let touches = strokes.indices.map { NinTouch(board: board, id: $0) }
        for (i, s) in strokes.enumerated() {
            let pts = s.points.map { CGPoint(x: $0.x * d, y: $0.y * d) }
            let ts = s.times.count == pts.count ? s.times : pts.indices.map { (s.times.first ?? 0) + Double($0) / 60 }
            events.append(Ev(t: ts[0], touch: i, kind: 0, p: pts[0]))
            for k in pts.indices.dropFirst() { events.append(Ev(t: ts[k], touch: i, kind: 1, p: pts[k])) }
            events.append(Ev(t: ts[ts.count - 1], touch: i, kind: 2, p: pts[pts.count - 1]))
        }
        events.sort { ($0.t, $0.kind == 2 ? 1 : 0) < ($1.t, $1.kind == 2 ? 1 : 0) }
        guard let t0 = events.first?.t, let t1 = events.last?.t else { return [] }
        var down = Set<Int>(), last = [Int: (Double, CGPoint)]()
        var sitting: [NinTouch] = []
        var frame = t0 + 1.0 / 60
        var lastFrame = t0
        func runFrames(until t: Double) {
            while frame <= t {
                for i in down.sorted() {
                    let tc = touches[i]
                    tc.now = frame; tc.dts = frame - lastFrame
                    tc.update()
                }
                lastFrame = frame
                frame += 1.0 / 60
            }
        }
        for e in events {
            runFrames(until: e.t)
            let tc = touches[e.touch]
            switch e.kind {
            case 0:
                tc.start = e.t; tc.now = e.t
                tc.samples.append((e.t, e.p))
                tc.record(e.p, fromUpdate: false)
                down.insert(e.touch)
                last[e.touch] = (e.t, e.p)
            case 1:
                guard let (pt, pp) = last[e.touch] else { continue }
                let len = hypot(e.p.x - pp.x, e.p.y - pp.y)
                let steps = max(1, Int(ceil(len * 0.25)))
                for k in 1 ... steps {
                    let f = Double(k) / Double(steps)
                    let q = CGPoint(x: pp.x + (e.p.x - pp.x) * CGFloat(f), y: pp.y + (e.p.y - pp.y) * CGFloat(f))
                    let tt = pt + (e.t - pt) * f
                    tc.now = tt
                    tc.samples.append((tt, q))
                    tc.record(q, fromUpdate: false)
                }
                last[e.touch] = (e.t, e.p)
            default:
                tc.now = e.t
                tc.markReleased()
                down.remove(e.touch)
                // Moopad::registerSittingTouch: collisions against the touches still down, then those already
                // released into the word, then each released touch's last point against this new contact.
                for o in down.sorted().map({ touches[$0] }) + sitting where tc.checkFingerCollisionDetachment(from: o) { break }
                for s in sitting where s.checkLastTouchFingerCollision(against: tc.startPos, at: tc.start) { break }
                sitting.append(tc)
            }
        }
        _ = t1
        return touches.sorted { $0.start < $1.start }
    }
}

/// Nintype's learned autospace factor f (AutospaceModule +0xac0, a ChasingFloat aiming at 1): an autospace
/// split that wins the top slot sets f = min(f, 0.85 gap / T) (onDetectEarlySplit); every 60 Hz frame it then
/// chases 1 by 1% of the distance, at most 0.004 (updateAutospaceTimedMerge). f scales the autospace time T
/// both in the split's eagerness and in the keyboards' merge window (SwipePath.mergeWindow).
final class NinAutospace {
    static let shared = NinAutospace()
    private let lock = NSLock()
    private var f: Float = 1
    private var at: TimeInterval = 0
    private let clock: () -> TimeInterval

    init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.clock = clock }

    func factor() -> Float {
        lock.lock(); defer { lock.unlock() }
        recover()
        return f
    }

    func earlySplit(gap: Float, delay T: Float) {
        lock.lock(); defer { lock.unlock() }
        recover()
        f = min(f, 0.85 * gap / max(T, 0.01))
    }

    private func recover() {
        let now = clock()
        var frames = Int((now - at) * 60)
        at += Double(frames) / 60
        while frames > 0, f < 1 {
            f = min(1, f + min(0.01 * (1 - f), 0.004))
            frames -= 1
        }
    }
}

extension NintypeDecoder {
    /// Nintype's touch units on iOS: it draws at content scale 2 on every retina iPhone, so its "Roen pixels" are
    /// points x 2 (Android: 640 across a 1.963-inch width, the same 326 per inch), and its UI scale (RoenGL +0x248,
    /// set by Moopad::signalDeviceTotalDimensions as surface pixels / screen points) is that same 2.
    static let pointDensity: CGFloat = 2
    static let pointUIScale: CGFloat = 2

    /// Mootouch::isSimpleTap for one finished touch (points in key-centre coordinates, with times): Nintype
    /// types it as a tap only when it stayed on its first key and ended close to where it began (40 px under
    /// 0.07 s, down to 4 px past 0.2 s); anything else is a stroke for the decoder. `density`: pixels per point.
    static func isSimpleTap(_ stroke: SwipeStroke, keyCentres: [CGPoint], density: CGFloat, uiScale: CGFloat = 1) -> Bool {
        guard stroke.points.count > 1, !keyCentres.isEmpty else { return true }
        return replay([stroke], board: NinBoard(keyCentres: keyCentres, density: density, uiScale: uiScale)).first?.isSimpleTap() ?? true
    }
}
