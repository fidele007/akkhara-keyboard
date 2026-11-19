//
//  NinSearch.swift
//  AkkharaKit
//
//  Nintype's PathSearch, ported (research/nintype-port-spec.md: "Search setup", "Soft index and
//  allowances", "Coverage", "Route coverage per trie node", "Search loop", "Branching",
//  "Search entry and results", "Helpers"). One search decodes one word from a set of touches.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct NinSearchParams {
    /// Moopad +0x1bc0, the search-effort setting (0 ... 1): bucket step allowances. 1.0, as Moopad's settings
    /// init stores it (settings_search_algo_effort_factor).
    var effort: Float = 1
    /// Moopad +0xeed0, exponent on the word prior: 1.0, as Moopad's settings init stores it.
    var priorExponent: Float = 1
    /// Nintype's slide_stop_means_double_letter (Xnl at Moopad+0x34100 +0x310; Resetter index 160, default
    /// off). On: a key doubles only where the finger paused (dl). Off: the geometric rule in maybeBranchInner
    /// and the same-letter penalty at the word's end.
    var slideStopMeansDoubleLetter = false
    /// Keys of a, e, i, o, u (calculateLastCharSameLetterSamePointPenalty's vowels), set by NintypeDecoder.
    var vowelKeys: Set<Int> = []
    /// The adaptive double-letter setting (syncDoubleLetterAllowances): on.
    var adaptiveDoubleLetters = true
    /// "Dynamic word splitting" (MooMergeBuffer::update 2b): split one gesture into two words at a timing gap.
    var autospaceSplitting = true
    /// Moopad +0xeec8 / 1000 times the learned factor: Nintype's autospace time (s). The keyboards pass the
    /// user's typical pause before continuing a word, which already sets their merge window the way
    /// absoluteAutospaceTimeLimit does (f T + 0.25, at most 0.67). 0.25 s = SwipePath.startingGap.
    var autospaceDelay: Float = 0.25
}

final class NinSearch {
    let board: NinBoard
    let trie: NinTrie
    let params: NinSearchParams
    var touches: [NinTouch]
    /// Letters typed before the swipe (the search starts at their trie node) and after it (words must end with them).
    var prefixKeys: [Int] = []
    var suffixKeys: [Int] = []
    /// Pair counts with the previous word, for the next-word ranker blend.
    var bigramCount: (String) -> Int = { _ in 0 }
    static let chainCurve = NinCurve([(0, 0), (1.4, 0.4), (4, 0.6), (10, 0.8), (15, 1)])
    /// modifyWordScoreDueToChainRanker's ratio r for a word. Nintype's chain ranker predicts the next
    /// words with a ratio; ours is the pair count on a log2 scale through the same curve (data adaptation).
    func chainRatio(_ word: String) -> Float? {
        let c = bigramCount(word)
        guard c > 0 else { return nil }
        let r = NinSearch.chainCurve(log2(1 + Float(c)))
        return r > 0.01 ? r : nil
    }

    // lists (gatherTouches)
    var all: [NinPoint] = []
    var generic: [NinPoint] = []
    var handVisit: [[NinPoint]] = [[], [], []]
    var handAll: [[NinPoint]] = [[], [], []]
    var importantCount = 0
    var islands = 0

    // times and counts (syncBaseTimes)
    var base = 0.0, firstFocus = 0.0, last = 0.0
    var multiPoints = 0, allPoints = 0, pauses = 0
    var literal = false
    var literalW: (Float, Float) = (1, 1)
    var wpm: Float = 0
    var wordMult: Float = 1
    var genericTotal: Float = 0
    var predictedLength: Float = 0     // +0x26c
    var charCount: Float = 0           // +0x268
    var overlapsFound = false

    // curve maps
    var genToTime = NinRunCurve(), timeToGen = NinRunCurve(), unitsToTime = NinRunCurve()

    // coverage caches
    var nthPlanar: [NinPlanarCoverage] = []
    var nthDir: [NinDirectionalCoverage] = []
    var slowSlide: [NinPlanarCoverage] = []
    var rough: [NinPlanarCoverage] = []
    var whole = NinPlanarCoverage()
    var ender: [NinPlanarCoverage] = [NinPlanarCoverage(), NinPlanarCoverage(), NinPlanarCoverage()]
    var dirCovSynced = false

    // route coverage memo: node -> (S, W, coverage)
    /// Per trie node (an array, not a dictionary: the coverage walk visits whole subtrees and hashing dominated).
    var compat: [(s: Float, w: Float, cov: Float)?] = []
    var maxCoverage: Float = 0         // +0x230

    // search state
    var stats: [NinStepStats] = []
    var buckets: [NinBucket] = []
    var results: [String: NinPath] = [:]
    var expansions: [String: Int] = [:]
    var prefixSteps: [String: Int] = [:]      // PathSearch +0x17f8: steps per letters-so-far
    var lengthSteps: [Int: Int] = [:]         // StepScoreStats +0xb0 list size per length
    var stepCount = 0
    let expansionCap = 4               // +0x8b0 = Moopad +0x58690, 4 in Moopad's constructor

    init(board: NinBoard, trie: NinTrie, touches: [NinTouch], params: NinSearchParams) {
        self.board = board; self.trie = trie; self.touches = touches; self.params = params
    }

    // MARK: - resetEx

    func run(limit: Int = 9) -> [NinPath] {
        gatherTouches()
        predictWordLength()
        gatherEnderPlanarCoverages()
        gatherRoughEstimatedPlanarCoverages()
        stats = (0 ..< 64).map { _ in NinStepStats() }
        compat = Array(repeating: nil, count: trie.nodes.count)
        syncStepAllowances()
        syncBucketStepAllowance(params.effort)
        let root = NinPath(search: self)
        for k in prefixKeys { guard let n = trie.child(root.node, k) else { return [] }; root.node = n }
        root.score = 999999
        pushQueue(root)
        while stepCount < 9999 { if !step() { break } }
        return listResults(limit)
    }

    // MARK: - gatherTouches

    func gatherTouches() {
        syncTouchIslandness()
        syncTouchLRNess()
        all = []
        for (ti, t) in touches.enumerated() {
            t.index = ti
            // resetEx: what an earlier search over these touches (e.g. before a split search) built per point
            for p in t.points + t.keyPoints {
                p.ntSame = []; p.ntOther = []; p.ntSameEarliest = 0; p.ntOtherEarliest = 0
                p.future = []; p.futureOther = []; p.dirCov = NinDirectionalCoverage()
            }
            for p in t.points { p.hand = t.hand; if p.isVisitation { all.append(p) } }
            for p in t.keyPoints { p.hand = t.hand; all.append(p) }
            for i in t.points.indices {
                t.points[i].prevInTouch = i > 0 ? t.points[i - 1] : nil
                t.points[i].nextInTouch = i + 1 < t.points.count ? t.points[i + 1] : nil
            }
        }
        all.sort { $0.focusStart < $1.focusStart }
        var gi = 0, oi = 0
        var hi = [0, 0, 0]
        generic = []; handVisit = [[], [], []]; handAll = [[], [], []]
        importantCount = 0
        for p in all {
            p.g = gi; p.overall = oi
            let hd = p.hand == 2 ? 2 : 1
            p.h = hi[hd]
            if p.isVisitation { handVisit[hd].append(p); hi[hd] += 1 }
            handAll[hd].append(p)
            oi += 1
            if p.isVisitation {
                generic.append(p); gi += 1
                if p.important { importantCount += 1 }
            }
        }
        link(all, \.prevAll, \.nextAll)
        link(generic, \.prevGen, \.nextGen)
        for hd in 1 ... 2 { link(handAll[hd], \.prevHandAll, \.nextHandAll); link(handVisit[hd], \.prevHandVisit, \.nextHandVisit) }
        for t in touches {
            t.syncVisitation()
            for p in t.points where !p.isVisitation { p.ownerG = t.importantClosest(to: p)?.g ?? 0 }
            for p in t.keyPoints { p.ownerG = t.importantClosest(to: p)?.g ?? 0 }
        }
        syncBaseTimes()
        syncDoubleLetterAllowances()
        syncLiteralTapModeness()
        syncFingerSpecifForelookAllowances(handVisit[1])
        syncFingerSpecifForelookAllowances(handVisit[2])
        syncOtherFingIndexes(1)
        syncOtherFingIndexes(2)
        syncGenericForelookAllowances()
        syncCKPointSoftIndexes()
        syncSoftIndexToTimeCurvemap()
        syncNextStepPoints()
        for t in touches { syncSlideVSHist(t) }
        for p in all { for n in 1 ... 3 { syncFuturePlanarCoverage(p, n) } }
        wpm = (((genericTotal + 1) / (Float(abs(last - base)) + 0.15)) * 60) / 5
        syncOverlaps()
        syncWordMultness()
    }

    private func link(_ list: [NinPoint], _ prev: ReferenceWritableKeyPath<NinPoint, NinPoint?>, _ next: ReferenceWritableKeyPath<NinPoint, NinPoint?>) {
        for i in list.indices {
            list[i][keyPath: prev] = i > 0 ? list[i - 1] : nil
            list[i][keyPath: next] = i + 1 < list.count ? list[i + 1] : nil
        }
    }

    func syncTouchIslandness() {
        for t in touches { t.island = -1 }
        var id = 0
        for t in touches where t.island == -1 {
            for o in touches where o !== t && o.island != -1 && t.overlapsWith(o) { t.island = o.island }
            if t.island != -1 { continue }
            t.island = id
            for o in touches where o !== t && t.overlapsWith(o) { o.island = id }
            id += 1
        }
        islands = id
    }

    func syncTouchLRNess() {
        for t in touches { t.hand = 0 }
        for t in touches.sorted(by: { $0.start < $1.start }) {
            if t.hand == 0 { t.hand = Float(t.averagePos().x) < board.boardWidth / 2 + Float(board.minX) ? 1 : 2 }
            for o in touches where o.hand == 0 && o.overlaps(t, slack: 0.01) { o.hand = t.hand == 1 ? 2 : 1 }
        }
    }

    func syncBaseTimes() {
        base = touches.map(\.start).min() ?? 0
        last = touches.map(\.end).max() ?? 0
        firstFocus = touches.compactMap { $0.points.first?.focusStart }.min() ?? base
        multiPoints = 0; allPoints = 0; pauses = 0
        for t in touches {
            if t.points.count > 1 { multiPoints += t.points.count }
            allPoints += t.points.count
            pauses += t.points.filter { $0.stillDwell > 0.04 }.count
            t.startedWithSearch = t.start - base < 0.04
        }
    }

    static let dlCurve = NinCurve([(0.05, 0), (0.15, 1)])
    func syncDoubleLetterAllowances() {
        guard params.adaptiveDoubleLetters, !generic.isEmpty else { return }
        var sum: Float = 0
        for p in generic { sum += p.stillDwell; p.dl = 0 }
        let threshold = sum / Float(generic.count) * 1.6
        for p in generic where p.stillDwell > threshold {
            let busy = touches.contains { $0 !== p.touch && p.focusStart < $0.end + 0.04 && $0.start - 0.04 < p.focusStart }
            if !busy { p.dl = NinSearch.dlCurve(p.stillDwell) }
        }
    }

    func syncLiteralTapModeness() {
        literal = !touches.isEmpty && touches.allSatisfy { $0.isSimpleTap() }
        literalW = literal ? (2.4, 3.9) : (1, 1)
    }

    func syncFingerSpecifForelookAllowances(_ list: [NinPoint]) {
        var si: Float = 0
        for i in list.indices {
            var sum: Float = 0, n = 0
            var j = i + 1
            while j < list.count, sum < 1.98 { sum += list[j].w494; n += 1; j += 1 }
            let p = list[i]
            p.lookahead = n
            let half = p.dl * 0.5
            si += half
            p.si = si
            si += half + (p.flags & 0x400 != 0 ? p.w498 * 0.5 : p.w498)
        }
    }

    func syncOtherFingIndexes(_ hand: Int) {
        var prev: NinPoint?
        for p in all where p.important && p.hand == hand {
            var q = prev?.nextAll ?? all.first
            while let qq = q, qq !== p {
                if qq.hand != hand {
                    if let a = prev {
                        let dt = p.focusStart - a.focusStart
                        qq.otherSI = dt > 0 ? a.si + (p.si - a.si) * Float((qq.focusStart - a.focusStart) / dt) : a.si
                    } else { qq.otherSI = p.si }
                }
                q = qq.nextAll
            }
            prev = p
        }
        if let a = prev {
            var q = a.nextAll
            while let qq = q { if qq.hand != hand { qq.otherSI = a.si }; q = qq.nextAll }
        }
    }

    static let leadCurve = NinCurve([(0, 0.5), (0.05, 0.2), (0.1, 0.1), (0.2, 0.05), (0.3, 0)])
    func syncGenericForelookAllowances() {
        struct E { var p: NinPoint?; var t: Double; var hand: Int; var s1: Float; var s2: Float }
        var es: [E] = generic.map { p in E(p: p, t: p.focusStart, hand: p.hand == 2 ? 2 : 1,
                                         s1: p.hand == 2 ? p.otherSI : p.si, s2: p.hand == 2 ? p.si : p.otherSI) }
        // The running sum's previous values start at the last lead-in entry's (two hands) or at 0, as in Nintype.
        var lead1: Float = 0, lead2: Float = 0
        if let f1 = handVisit[1].first, let f2 = handVisit[2].first {
            let t1 = Float(f1.focusStart - base), t2 = Float(f2.focusStart - base)
            let g = NinSearch.leadCurve(abs(t1 - t2))
            let share = (g + t1) / (t1 + t2 + g + g)
            lead1 = -0.95 * share; lead2 = -0.95 * (1 - share)
            for k in 0 ..< 20 {
                let f = Float(k) / 20
                es.append(E(p: nil, t: f1.focusStart - Double(f * 0.2), hand: 1, s1: -f * share, s2: .nan))
                es.append(E(p: nil, t: f2.focusStart - Double(f * 0.2), hand: 2, s1: .nan, s2: -f * (1 - share)))
            }
        }
        es.sort { $0.t < $1.t }
        // Fill each hand's missing value by interpolation in time between that hand's entries.
        for which in 1 ... 2 {
            var lastKnown: Int?
            for i in es.indices {
                let own = which == 1 ? es[i].s1 : es[i].s2
                let isOwn = es[i].hand == which || (es[i].p != nil && !own.isNaN && es[i].p!.hand == which)
                if isOwn && !own.isNaN {
                    if let a = lastKnown, i - a > 1 {
                        let va = which == 1 ? es[a].s1 : es[a].s2
                        for j in a + 1 ..< i {
                            let dt = es[i].t - es[a].t
                            let v = dt > 0 ? va + (own - va) * Float((es[j].t - es[a].t) / dt) : va
                            if which == 1 { es[j].s1 = v } else { es[j].s2 = v }
                        }
                    } else if lastKnown == nil {
                        for j in 0 ..< i { if which == 1 { es[j].s1 = own } else { es[j].s2 = own } }
                    }
                    lastKnown = i
                }
            }
            if let a = lastKnown {
                let va = which == 1 ? es[a].s1 : es[a].s2
                for j in a ..< es.count { if which == 1 { es[j].s1 = va } else { es[j].s2 = va } }
            }
            for j in es.indices { if which == 1, es[j].s1.isNaN { es[j].s1 = 0 } ; if which == 2, es[j].s2.isNaN { es[j].s2 = 0 } }
        }
        // Clamp negatives from the end with a running minimum.
        var m1: Float = 999, m2: Float = 999
        for i in es.indices.reversed() {
            if es[i].s1 < 0 || m1 < 0 { m1 = min(m1, es[i].s1); es[i].s1 = m1 }
            if es[i].s2 < 0 || m2 < 0 { m2 = min(m2, es[i].s2); es[i].s2 = m2 }
        }
        var gsum: Float = 0, gmin: Float = 9999
        var p1 = lead1, p2 = lead2
        for e in es {
            gsum += (e.s1 - p1) + (e.s2 - p2)
            p1 = e.s1; p2 = e.s2
            if let p = e.p { p.gsi = gsum; gmin = min(gmin, gsum) }
        }
        genericTotal = gsum
        if gmin + 0.01 < gsum {
            for p in generic { p.gsi = gsum + (gsum / (gsum - gmin)) * (p.gsi - gsum) }
        }
        for i in generic.indices {
            var sum: Float = 0, n = 0, j = i + 1
            var prev = generic[i].gsi
            while j < generic.count, sum < 2.98 { sum += generic[j].gsi - prev; prev = generic[j].gsi; n += 1; j += 1 }
            generic[i].gLookahead = n
        }
    }

    func syncCKPointSoftIndexes() {
        var prevImp: NinPoint?
        for p in all {
            if p.isKeyChange, let o = p.owner {
                // syncSameFingSoftIndexToParentForCKPoint
                if p.focusStart < o.focusStart {
                    if let pr = o.prevHandVisit {
                        let dt = o.focusStart - pr.focusStart
                        p.si = dt > 0 ? pr.si + (o.si - pr.si) * Float((p.focusStart - pr.focusStart) / dt) : pr.si
                    } else { p.si = o.si }
                } else if let n = o.nextHandVisit {
                    let dt = n.focusStart - o.focusStart
                    p.si = dt > 0 ? o.si + (n.si - o.si) * Float((p.focusStart - o.focusStart) / dt) : o.si
                } else { p.si = o.si }
            }
            if p.important {
                if let a = prevImp {
                    var q = a.nextAll
                    while let qq = q, qq !== p {
                        if qq.isKeyChange {
                            let dt = p.focusStart - a.focusStart
                            qq.gsi = dt > 0 ? a.gsi + (p.gsi - a.gsi) * Float((qq.focusStart - a.focusStart) / dt) : a.gsi
                        }
                        q = qq.nextAll
                    }
                }
                prevImp = p
            }
        }
        if let a = prevImp { var q = a.nextAll; while let qq = q { if qq.isKeyChange { qq.gsi = a.gsi }; q = qq.nextAll } }
        // Key-change points before the first important point keep their soft index, as in Nintype.
    }

    func syncSoftIndexToTimeCurvemap() {
        genToTime.clear(); timeToGen.clear(); unitsToTime.clear()
        for p in generic {
            let t = Float(p.pTime - base)
            genToTime.set(p.gsi, t)
            timeToGen.set(t, p.gsi)
            if touches.count == 1 { unitsToTime.set(p.pathUnits, t) }
        }
    }

    // considerAddingNextStep
    static let sameSICurve = NinCurve([(0, 0.5), (0.3, 0.85), (1, 1), (2, 0.6), (3, 0.3), (4, 0.1)])
    static let crossSICurve = NinCurve([(-3, 0.2), (-2, 0.6), (-1, 0.85), (0, 0.9), (1, 1), (2, 0.85), (3, 0.7), (4, 0.4), (5, 0.1)])
    func syncNextStepPoints() {
        for t in touches {
            for a in t.points {
                for o in touches { for b in o.points { considerAddingNextStep(a, b) }; for b in o.keyPoints { considerAddingNextStep(a, b) } }
                a.ntSame.sort { $0.2 > $1.2 }
            }
        }
    }

    func considerAddingNextStep(_ a: NinPoint, _ b: NinPoint) {
        var w: Float
        let dt = Float(b.focusStart - a.focusStart)
        if a.hand == b.hand {
            var ok = false
            if !(b.h < a.h) && !(Double(dt) > 0.14 && a.h + a.lookahead < b.h) {
                ok = dt >= -0.07 && b.flags & 0x6000 != 0x6000
            }
            let tw: Float = dt > 0.03 ? 1 : dt > 0 ? 0.76 : dt > -0.03 ? 0.4 : 0.1
            w = tw * NinSearch.sameSICurve(b.si - a.si)
            if !ok { return }
        } else {
            if b.flags & 0x6000 == 0x6000 { return }
            w = 1
        }
        guard Double(dt) <= 0.34 || b.g <= a.gLookahead + a.g else { return }
        guard a.g - 3 <= b.g || a.focusStart - 0.16 <= b.focusEnd else { return }
        guard a.focusStart - 0.24 <= b.focusEnd else { return }
        if a.hand != b.hand {
            let tw: Float = dt > -0.05 ? 1 : Double(dt) > -0.15 ? 0.8 : dt > -0.3 ? 0.6 : 0.1
            w = tw * NinSearch.crossSICurve(b.gsi - a.gsi)
        }
        for i in b.travs.indices {
            let entry = (b, i, w * b.travs[i].score)
            if b.hand == a.hand {
                a.ntSameEarliest = a.ntSame.isEmpty ? b.focusStart : min(a.ntSameEarliest, b.focusStart)
                a.ntSame.append(entry)
            } else {
                a.ntOtherEarliest = a.ntOther.isEmpty ? b.focusStart : min(a.ntOtherEarliest, b.focusStart)
                a.ntOther.append(entry)
            }
        }
    }

    func syncSlideVSHist(_ t: NinTouch) {
        for p in t.points { p.slideVS = [] }
        for o in touches where o.start < t.end {
            // Targets are the points that came before p (Nintype skips q.focusStart >= p.focusStart).
            for p in t.points { for q in o.points where q !== p && q.focusStart < p.focusStart { p.considerSlideVSHist(sameTouch: o === t, other: q, board: board) } }
        }
        for p in t.points { p.slideVS.sort { $0.1 > $1.1 }; if p.slideVS.count > 3 { p.slideVS = Array(p.slideVS.prefix(3)) } }
    }

    static let future1 = NinCurve([(1, 1), (1.5, 0.6), (2.3, 0)])
    static let future2 = NinCurve([(2, 1), (2.7, 0.6), (3.5, 0)])
    static let future3 = NinCurve([(3, 1), (3.7, 0.6), (4.5, 0)])
    func syncFuturePlanarCoverage(_ p: NinPoint, _ n: Int) {
        let curve = n == 1 ? NinSearch.future1 : n == 2 ? NinSearch.future2 : NinSearch.future3
        let limit: Float = n == 1 ? 2.3 : n == 2 ? 3.5 : 4.4
        let back: Float = n == 1 ? -1.3 : n == 2 ? -1.1 : -0.8
        while p.future.count < n { p.future.append(NinPlanarCoverage()); p.futureOther.append(NinPlanarCoverage()) }
        var q: NinPoint? = p
        while let qq = q {
            let gd = qq.gsi - p.gsi, sd = qq.si - p.si
            if gd > limit && sd > limit { break }
            let w = max(curve(gd), curve(sd))
            if w > 0.01 { cover(qq, w, into: &p.future[n - 1]) }
            q = qq.nextHandAll
        }
        var o = closerAnyFinger(p, shiftedBy: back)
        while let oo = o {
            if oo.hand != p.hand {
                let gd = oo.gsi - p.gsi, sd = oo.si - p.otherSI
                let g2 = n <= Int(gd) ? gd : (abs(Float(n) - gd) >= 1 ? gd + 1 : Float(n))
                if g2 > limit && sd > limit { break }
                let w = max(curve(g2), curve(sd))
                if w > 0.01 { cover(oo, w, into: &p.futureOther[n - 1]) }
            }
            o = oo.nextAll
        }
    }

    private func closerAnyFinger(_ p: NinPoint, shiftedBy d: Float) -> NinPoint? {
        let target = p.gsi + d
        var q: NinPoint? = p
        if d <= 0 { while let qq = q, target <= qq.gsi, let pr = qq.prevAll { q = pr } } else { while let qq = q, qq.gsi <= target, let nx = qq.nextAll { q = nx } }
        return q
    }

    func syncOverlaps() {
        overlapsFound = false
        for t in touches {
            for p in t.keyPoints {
                let tt = p.focusStart
                if touches.contains(where: { $0.hand != t.hand && tt >= $0.start - 0.03 && tt <= $0.end + 0.03 }) {
                    p.multitouching = true; overlapsFound = true
                }
            }
        }
    }

    static let multCurve = NinCurve([(1, 1), (2, 1), (3, 0.96), (4, 0.9), (5, 0.85), (6, 0.8), (7, 0.7), (10, 0.6), (15, 0.4)])
    func syncWordMultness() {
        let m: Float = allPoints == 0 ? 1 : 1 - Float(multiPoints) / Float(allPoints)
        var v: Float = importantCount == 0 ? 0 : Float((islands - 1) / max(importantCount, 1)) * 0.5
        v += m * 0.5
        let c = NinSearch.multCurve(Float(importantCount))
        v = (1 - c) + c * v
        let pz: Float = touches.count == 1 ? powf(max(0, min(1, Float(pauses) / 3)), 0.4) : max(0, min(1, Float(pauses) / 5))
        wordMult = 1 - (pz + v * (1 - pz))
    }

    func predictWordLength() {
        charCount = touches.reduce(0) { $0 + $1.predictCharCount() }
        var m1: Float = -1, m2: Float = -1
        for p in generic { if p.hand == 2 { m2 = max(m2, p.si) } else { m1 = max(m1, p.si) } }
        predictedLength = m1 + m2 + 2
    }

    static let stepCurve = NinCurve([(3, 1), (4, 0.5), (5, 0.15), (6, 0)])
    func syncStepAllowances() {
        let c = NinSearch.stepCurve(predictedLength)
        buckets = [NinBucket(allowance: Int(c * 25 + (1 - c) * 7)), NinBucket(allowance: Int(c * 45 + (1 - c) * 24)),
                   NinBucket(allowance: Int(c * 65 + (1 - c) * 35)), NinBucket(allowance: Int(c * 50 + (1 - c) * 100))]
        stats[1].capacity = max(Int(c * 25 + (1 - c) * 7), 36)
        stats[2].capacity = max(Int(c * 45 + (1 - c) * 24), 36)
        stats[3].capacity = max(Int(c * 65 + (1 - c) * 35), 36)
    }

    func syncBucketStepAllowance(_ p: Float) {
        let f = (1 - p) * 5
        buckets[0].allowance = 7
        buckets[1].allowance = Int(p * 24 + f)
        buckets[2].allowance = Int(p * 35 + f)
        buckets[3].allowance = Int(p * 100 + (1 - p) * 19)
    }

    // MARK: - coverage

    @inline(__always) func cover(_ p: NinPoint, _ w: Float, into cov: inout NinPlanarCoverage) {
        let e: Float = p.isKeyChange ? 0.3 : 0.9
        for t in p.travs { cov.record(t.key, w * ninSgnPow(t.score / 6, e), p.focusStart) }
        cov.coverers += w
    }

    func nthCharTimes(_ n: Int) -> (Float, Float, Float) {
        let nf = Float(n)
        let r = min(powf(nf / 1.5, 0.9), powf(nf * 0.3, 0.65) + 1.3)
        var lo = nf - r, hi = nf + r
        let tm = genToTime.get(nf)
        let a = timeToGen.getInterpolated(tm - 0.25), b = timeToGen.getInterpolated(tm + 0.25)
        let s = powf(nf * 0.4, 0.65) + 1.5
        lo = min(lo, max(nf - s, a)); hi = max(hi, min(nf + s, b))
        lo = min(lo, nf - 0.1); hi = max(hi, nf + 0.1)
        return (lo, nf, hi)
    }

    func nthPlanarCoverage(_ n: Int) -> NinPlanarCoverage {
        while nthPlanar.count <= n {
            let k = nthPlanar.count
            var cov = NinPlanarCoverage()
            let (lo, mid, hi) = nthCharTimes(k)
            var win = NinRunCurve()
            win.set(lo - 0.5, 0); win.set(lo, 0.5); win.set(mid, 1); win.set(hi, 0.5); win.set(hi + 0.5, 0)
            if let g0 = all.first {
                var q: NinPoint? = g0
                while let qq = q {
                    let d = abs(qq.gsi - g0.gsi)
                    if d >= hi + 0.5 { break }
                    if d >= lo - 0.5 {
                        let w = win.get(d)
                        if w > 0.01 { cover(qq, w, into: &cov) }
                    }
                    q = qq.nextAll
                }
            }
            nthPlanar.append(cov)
        }
        return nthPlanar[n]
    }

    func slowSlideCoverage(_ n: Int) -> NinPlanarCoverage {
        while slowSlide.count <= n {
            let k = slowSlide.count
            var cov = NinPlanarCoverage()
            if touches.count == 1 {
                // getSlowSlidePlanarCoverageTimes: its own window (n / 1.3, no time widening), on cumulative key
                // units (x 1/0.63).
                let nf = Float(k)
                let r = min(powf(nf / 1.3, 0.9), powf(nf * 0.3, 0.65) + 1.3)
                let lo0 = min(nf - r, nf - 0.1), mid0 = nf, hi0 = max(nf + r, nf + 0.1)
                let lo = lo0 * 1.5873016, mid = mid0 * 1.5873016, hi = hi0 * 1.5873016
                var win = NinRunCurve()
                win.set(lo - 0.5, 0); win.set(lo, 0.5); win.set(mid, 1); win.set(hi, 0.5); win.set(hi + 0.5, 0)
                var q = all.first
                while let qq = q {
                    let x = qq.pathUnits
                    if x >= hi + 0.5 { break }
                    if x >= lo - 0.5 { let w = win.get(x); if w > 0.01 { cover(qq, w, into: &cov) } }
                    q = qq.nextAll
                }
            }
            slowSlide.append(cov)
        }
        return slowSlide[n]
    }

    static let ender1 = NinCurve([(-0.5, 0), (0, 1), (1, 0.3), (1.5, 0)])
    static let ender2 = NinCurve([(-0.2, 0), (0, 0.9), (0.2, 0.9), (1, 1), (2, 0.5), (3.3, 0)])
    static let ender3 = NinCurve([(0.2, 0.7), (0.6, 1), (1, 1), (2, 1), (3, 0.8), (4, 0.5), (4.9, 0)])
    func gatherEnderPlanarCoverages() {
        guard let L = all.last else { return }
        for n in 1 ... 3 {
            let curve = n == 1 ? NinSearch.ender1 : n == 2 ? NinSearch.ender2 : NinSearch.ender3
            let limit: Float = n == 1 ? 1.5 : n == 2 ? 2.3 : 4.3
            var cov = NinPlanarCoverage()
            var q: NinPoint? = L
            while let qq = q {
                var d = abs(qq.nonGenericSoftIndexDistance(L))
                if n != 1, d > 1.5 {
                    let f = max(0, min(1, (d - 2.5) * 0.5))
                    d = abs(qq.gsi - L.gsi) * f + d * (1 - f)
                }
                if abs(qq.gsi - L.gsi) > limit && d > limit { break }
                let w = curve(d)
                if w > 0.01 { cover(qq, w, into: &cov) }
                q = qq.prevAll
            }
            ender[n - 1] = cov
        }
    }

    static let roughSpread = NinCurve([(1, 0.8), (2, 0.6), (3, 0.5), (4, 0.4)])
    static let roughFall = NinCurve([(0, 1), (1, 0.6), (2, 0.1), (3, 0)])
    func gatherRoughEstimatedPlanarCoverages() {
        rough = Array(repeating: NinPlanarCoverage(), count: 21)
        whole = NinPlanarCoverage()
        let T = genericTotal
        for q in all {
            for k in 0 ..< 21 {
                let x = T * Float(k) / 20
                let w = NinSearch.roughFall(abs(q.gsi - T * Float(k) / 20) * NinSearch.roughSpread(x))
                if w > 0.01 { cover(q, w, into: &rough[k]) }
            }
            cover(q, 1, into: &whole)
        }
    }

    /// checkCoverage(letter i of a word, word length, length estimate, key).
    func checkCoverage(_ i: Int, _ len: Int, _ len2: Int, _ key: Int) -> Float {
        let f1: Float = len > 1 ? Float(i - 1) / Float(len - 1) : 0
        let f2: Float = len2 > 1 ? Float(i - 1) / Float(len2 - 1) : 1
        let top = rough.count - 1
        guard top >= 0 else { return 0 }
        let a = min(max(Int(f1 * Float(top)), 0), top), b = min(max(Int(f2 * Float(top)), 0), top)
        // From b (the second length's index) up to a, at least once; b past a checks only b.
        var best: Float = 0
        var idx = b
        while true {
            let i2 = min(idx, top)
            let e: Float = a - b > 0 ? Float(len2) + Float(len - len2) * Float(i2 - b) / Float(a - b) : Float(len2)
            let d = predictedLength - e
            var m: Float = 1
            if d > 0 { m = 1 - 0.3 * sqrtf(d) } else if d < -5 { m = 1 - 0.3 * sqrtf(-5 - d) }   // too long by over 5
            best = max(best, m * rough[i2].coverage(key))
            idx = i2 + 2
            if i2 >= a { break }
        }
        return best
    }

    /// checkTouchCoverageByLetters(word).
    static let windowByLength: [Int] = [0, 1, 1, 1, 2, 2, 2, 3, 3, 3]
    /// Per generic point, fixed for the search: its place in the swipe (gsi share), each key's trav
    /// coverage (row-major, `byLetterKeys` wide), and the next point in its touch with the share weight.
    private var byLetter: (frac: [Float], cov: [Float], next: [Int], w498: [Float])?
    private var byLetterKeys = 0

    private func byLetterTable() -> (frac: [Float], cov: [Float], next: [Int], w498: [Float]) {
        if let t = byLetter { return t }
        let gl = generic.last
        let spread = last - base >= 0.01 && (gl?.gsi ?? 0) > 0
        var width = 0
        for p in generic { p.populateTravCache(); width = max(width, p.travCache.count) }
        var cov = [Float](repeating: 0, count: generic.count * width)
        for (i, p) in generic.enumerated() { for (k, v) in p.travCache.enumerated() { cov[i * width + k] = v } }
        let t = (frac: generic.map { spread ? $0.gsi / gl!.gsi : 0 },
                 cov: cov,
                 next: generic.map { p -> Int in
                     guard p.w498 < 0.99, let n = p.nextInTouch, n.g >= 0, n.g < generic.count else { return -1 }
                     return n.g
                 },
                 w498: generic.map(\.w498))
        byLetter = t; byLetterKeys = width
        return t
    }

    func touchCoverageByLetters(_ keys: [Int]) -> Float {
        guard !keys.isEmpty, !generic.isEmpty else { return 1 }
        let k = keys.count - 1 < 10 ? NinSearch.windowByLength[keys.count - 1] : 4
        let t = byLetterTable(), width = byLetterKeys
        let n = generic.count
        var raw = [Float](repeating: 0, count: n)
        for i in 0 ..< n {
            // checkCoverageByLetters over the letters around this point's share of the word
            let c = min(Int(t.frac[i] * Float(keys.count - 1)), keys.count - 1)
            var best: Float = 0
            for j in max(c - k, 0) ..< min(c + k + 1, keys.count) {
                let key = keys[j]
                if key >= 0, key < width { best = max(best, t.cov[i * width + key]) }
            }
            raw[i] = best
        }
        // A point and its next point in the touch share coverage both ways (from the raw values), as in Nintype.
        var acc = raw
        var ws: Float = 0, s: Float = 0
        for i in 0 ..< n {
            let g = t.next[i]
            if g >= 0 {
                acc[i] = max(acc[i], (1 - t.w498[i]) * raw[g])
                acc[g] = max(acc[g], (1 - t.w498[i]) * raw[i])
            }
            let v = acc[i], w = powf(1.02 - v, 0.6) * 9 + 1
            ws += w; s += v * w
        }
        return powf(s / ws, 0.9)
    }

    static let enderLengthCurve = NinCurve([(0, 1), (1, 0.7), (2, 0.5), (3, 0.3), (4, 0.1)])
    func enderLengthMult(_ len: Int) -> Float { NinSearch.enderLengthCurve(predictedLength - Float(len)) }
    func enderMult(_ len: Int, _ lastKey: Int) -> Float {
        var m: Float = 1
        if lastKey >= 0 { m = max(0, sqrtf(max(0, ender[0].coverage(lastKey)))); if ender[0].coverage(lastKey) < 0 { m = 0 } }
        return min(enderLengthMult(len), m)
    }

    // MARK: route coverage (CompactTrieNode::syncCompat)

    func nodeCoverage(_ n: Int) -> Float {
        if let c = compat[n] { return c.cov }
        computeCompat(n)
        return compat[n]?.cov ?? 0
    }

    private func computeCompat(_ n: Int) {
        let parents = trie.parents
        var chain: [Int] = []
        var c = n
        while c > 0, compat[c] == nil { chain.append(c); c = Int(parents[c]) }
        var s: Float = 0, w: Float = 0
        if c > 0, let pc = compat[c] { s = pc.s; w = pc.w }
        for node in chain.reversed() {
            let depth = Int(trie.nodes[node].depth) - 1 - prefixKeys.count   // letters before this one (first-letter nodes have depth 1)
            let key = Int(trie.nodes[node].key)
            var cov: Float = 1
            if depth >= 0 {
                cov = nthPlanarCoverage(depth).coverage(key)
                if touches.count == 1 { cov = max(cov, slowSlideCoverage(depth).coverage(key)) }
                cov = max(cov, 0)
            }
            let wt = powf(1 - cov, 0.6) * 5 + 1
            s += cov * wt; w += wt
            compat[node] = (s, w, -1)
        }
        // coverage values bottom-up, from the requested node's subtree
        finishCoverage(n)
    }

    private func finishCoverage(_ n: Int) {
        guard let e = compat[n], e.cov < 0 else { return }
        var est: Float = 1
        if trie.endsRun(n), (e.s + 2) / (e.w + 2) < 0.62 { est = 0 }
        let len = Int(trie.nodes[n].depth) - prefixKeys.count
        let ender = enderMult(len, Int(trie.nodes[n].key))
        var best: Float = 0
        if est > 0 || !trie.endsRun(n) {
            for ch in trie.children(n) {
                if compat[ch] == nil {
                    let depth = Int(trie.nodes[ch].depth) - 1 - prefixKeys.count, key = Int(trie.nodes[ch].key)
                    var cov: Float = 1
                    if depth >= 0 {
                        cov = nthPlanarCoverage(depth).coverage(key)
                        if touches.count == 1 { cov = max(cov, slowSlideCoverage(depth).coverage(key)) }
                        cov = max(cov, 0)
                    }
                    let wt = powf(1 - cov, 0.6) * 5 + 1
                    compat[ch] = (e.s + cov * wt, e.w + wt, -1)
                }
                finishCoverage(ch)
                best = max(best, compat[ch]!.cov)
            }
        }
        // The word's own coverage, after the children: it only counts when it beats their best, so the
        // costly letter check is skipped when it can't.
        var wc: Float = 0
        if trie.isWord(n), est > 0, enderLengthMult(len) > 0.56, ender > best {
            let keys = Array(trie.keys(to: n, parents: trie.parents).dropFirst(prefixKeys.count))
            var s: Float = 0, w: Float = 0
            for (i, k) in keys.enumerated() {
                let cv = checkCoverage(i + 1, keys.count, keys.count, k)
                let wt = powf(max(0, 1 - cv), 0.6) * 5 + 1
                s += cv * wt; w += wt
            }
            wc = sqrtf(max(0, min(est, s / w))) * powf(Float(trie.nodes[n].bestByte) / 255, 0.27027)
            if wc > best { wc = min(wc, touchCoverageByLetters(keys)) }
        }
        let value = max(best, min(wc, ender))
        compat[n] = (e.s, e.w, value)
        maxCoverage = max(maxCoverage, value)
    }

    // MARK: - search loop

    func pushQueue(_ path: NinPath) {
        let len = path.letters
        stats[min(len, 63)].recordQueue(path, cap: expansionCap)
        let b = len <= 1 ? 0 : len == 2 ? 1 : len == 3 ? 2 : 3
        buckets[b].push(path)
    }

    func topStep() -> (NinPath, Int)? {
        for i in buckets.indices { if let p = buckets[i].maybeTakeTop() { return (p, i) } }
        return nil
    }

    func step() -> Bool {
        guard let (path, b) = topStep() else { return false }
        if path.letters >= 2 {
            let w = path.keysString
            let c = (expansions[w] ?? 0) + 1
            expansions[w] = c
            if c > expansionCap { return true }
        }
        buckets[b].steps += 1
        stepCount += 1
        if path.letters > 0 {
            let w = path.keysString
            let c = (prefixSteps[w] ?? 0) + 1
            prefixSteps[w] = c
            path.prefixSteps = c
        }
        let n = (lengthSteps[path.letters] ?? 0) + 1
        lengthSteps[path.letters] = n
        path.lengthSteps = n
        stats[min(path.letters, 63)].recordArrival(path.score)
        if path.letters == 0 {
            for t in touches { seekNextStep(path, t, keyChange: false); seekNextStep(path, t, keyChange: true) }
        } else {
            seekPreordainedNextSteps(path)
        }
        return true
    }

    func cutoff(_ len: Int) -> Float { stats[min(len, 63)].cutoff }

    func seekNextStep(_ path: NinPath, _ t: NinTouch, keyChange: Bool) {
        let F = path.fing(t.hand)
        let cF = F.handIndex
        let fingList = handVisit[t.hand == 2 ? 2 : 1]
        let aF = !fingList.isEmpty ? fingList[min(max(cF, 0), fingList.count - 1)].lookahead : 2
        let gP = path.genericPos
        let aG = !generic.isEmpty ? generic[min(max(gP, 0), generic.count - 1)].gLookahead : 2
        for p in keyChange ? t.keyPoints : t.points {
            if !p.isKeyChange { if !p.important { continue } } else if p.flags & 0x4000 != 0 { continue }
            guard p.h <= aF + cF || p.focusStart - F.arrival <= 0.14 else { continue }
            guard cF - 2 <= p.h || F.arrival - 0.16 <= p.focusEnd else { continue }
            guard cF <= p.h, F.arrival - 0.07 <= p.focusEnd else { continue }
            // Both against the path's latest arrival (+0x60), as Nintype measures them.
            guard p.g <= aG + gP || p.focusStart - path.maxArrival <= 0.34 else { continue }
            guard gP - 3 <= p.g || path.maxArrival - 0.44 <= p.focusEnd else { continue }
            for ti in p.travs.indices { branchFrom(path, t, p, ti, useWindowStart: false) }
        }
    }

    func seekPreordainedNextSteps(_ path: NinPath) {
        let last = path.fing(path.lastHand == 0 ? 1 : path.lastHand)
        let other = path.fing(path.lastHand == 2 ? 1 : 2)
        guard let a = last.point.map({ $0.isKeyChange ? ($0.owner ?? $0) : $0 }) else { return }
        // Nintype merges two lists by score: the chosen one (the other finger's same-hand list, or this point's
        // other-hand list) and this point's same-hand list, which wins ties.
        let own = a.ntSame
        let chosen: [(NinPoint, Int, Float)]
        if let o = other.point.map({ $0.isKeyChange ? ($0.owner ?? $0) : $0 }), o.ntSameEarliest > a.ntOtherEarliest {
            chosen = o.ntSame
        } else {
            chosen = a.ntOther
        }
        var i = 0, j = 0
        var seen = Set<Int>()                      // each traversal once per call (Nintype stamps it)
        while i < chosen.count || j < own.count {
            let entry: (NinPoint, Int, Float)
            if i < chosen.count, j >= own.count || chosen[i].2 > own[j].2 { entry = chosen[i]; i += 1 } else { entry = own[j]; j += 1 }
            let (p, ti, _) = entry
            if !seen.insert(ObjectIdentifier(p).hashValue &* 31 &+ ti).inserted { continue }
            // A new key on the finger's current or previous point is skipped.
            let F = path.fing(p.touch.hand)
            if p.travs[ti].key != F.lastKey, p === F.point || p === F.previous { continue }
            branchFrom(path, p.touch, p, ti, useWindowStart: true)
        }
    }

    private func branchFrom(_ path: NinPath, _ t: NinTouch, _ p: NinPoint, _ ti: Int, useWindowStart: Bool) {
        let trav = p.travs[ti]
        let F = path.fing(t.hand)
        let off = path.letters > 0 ? 0.01 : 0.0
        var arrival: Double, visit: Double
        if p.dwell >= 0.12 {
            let a = off + F.arrival, b = off + p.focusStart
            let e = p.focusEnd - 0.01
            visit = b <= a ? min(a, e) : b
            arrival = max(a, b)
        } else {
            visit = useWindowStart ? p.winStart : p.focusStart
            arrival = max(off + F.arrival, visit)
        }
        let at = path.letters > 0 ? arrival : visit
        maybeBranch(path, t, p, trav, at, visit)
        if path.letters > 0, !p.isKeyChange, !path.justVisited(p), (useWindowStart ? F.point === p : path.hasVisited(p)) {
            let later = max(F.arrival, p.focusEnd)
            if at + 0.04 < later, p.age > 0.08 {
                maybeBranch(path, t, p, trav, later, max(off + p.focusStart, p.focusEnd))
            }
        }
    }

    func maybeBranch(_ path: NinPath, _ t: NinTouch, _ p: NinPoint, _ trav: NinTrav, _ arrival: Double, _ visit: Double) {
        // canAdvanceEx: the plain advance and, independently, one branch per letter the finger cut past.
        if trie.child(path.node, trav.key) != nil { branchInner(path, t, p, trav, arrival, visit, skipVia: nil) }
        if path.letters >= 3, path.prefixSteps <= 3, path.lengthSteps <= 5 {
            for mid in trie.children(path.node) where trie.child(mid, trav.key) != nil {
                branchInner(path, t, p, trav, arrival, visit, skipVia: mid)
            }
        }
    }

    // MARK: maybeBranchInner

    static let c0Window = 0.15
    private func branchInner(_ parent: NinPath, _ t: NinTouch, _ p: NinPoint, _ trav: NinTrav,
                             _ arrival: Double, _ visit: Double, skipVia: Int?) {
        let cut = cutoff(parent.letters + 1)
        let path = NinPath(copy: parent)
        var c0: Float = 0
        if parent.letters == 0 {
            // Not important: 25. The first generic point: free. Another touch's first point (0x800) within
            // 0.15 s of the first focus: (dt / 0.15)^2 * 0.6. Otherwise 25.
            c0 = 25
            if p.important {
                if p.g == 0 { c0 = 0 } else if p.flags & 0x800 != 0 {
                    let dt = abs(p.focusStart - firstFocus)
                    if dt < NinSearch.c0Window { let x = Float(dt / NinSearch.c0Window); c0 = x * x * 0.6 }
                }
            }
        }
        if parent.score - c0 < cut { return }
        let hand = t.hand == 2 ? 2 : 1
        let oldF = parent.fing(hand)
        let lastF = parent.fing(parent.lastHand == 0 ? hand : parent.lastHand)
        var nf = path.fing(hand)
        nf.previous = nf.point
        nf.point = p
        path.lastHand = hand
        let sameKey = trav.key == oldF.lastKey
        let sameTouch = t.index == oldF.touchIndex
        // advance
        if let mid = skipVia {
            path.node = mid
            guard let n2 = trie.child(mid, trav.key) else { return }
            path.node = n2
            path.letters += 2; path.lettersAdvanced += 2; path.skipped += 1
            path.syncSkipScore()
            path.updateSubscore(parent.skipMult, path.skipMult)
            if path.score < cut { return }
        } else {
            guard let n = trie.child(parent.node, trav.key) else { return }
            path.node = n
            path.letters += 1; path.lettersAdvanced += 1
        }
        path.keys.append(trav.key)
        nf.lastGeneric = p.g
        nf.lastKey = trav.key
        nf.touchIndex = t.index
        nf.letters += 1
        nf.handIndex = p.h
        path.genericPos = p.g
        path.overallPos = p.overall
        path.sameKeySameTouch = sameKey && sameTouch
        path.setFing(hand, nf)
        // 1. route coverage
        path.syncRouteCoverage()
        path.updateSubscore(parent.route, path.route)
        if path.score < cut { return }
        // 2. times
        nf = path.fing(hand)
        nf.visit = visit
        path.lastArrival = arrival
        nf.arrival = arrival
        path.maxArrival = max(path.maxArrival, arrival)
        path.maxGeneric = max(path.maxGeneric, p.gsi)
        path.maxOwnerFocusEnd = max(path.maxOwnerFocusEnd, (p.owner ?? p).focusEnd)
        path.setFing(hand, nf)
        path.syncNotLongEnough()
        path.updateSubscore(parent.notLong, path.notLong)
        if path.score < cut { return }
        // 3. future coverage: disabled in Nintype (traceFutureCoverage sets 1)
        // 4. back-travel
        var cross: Float = 1
        if visit < oldF.visit {
            let m = NinPath.backTouch(oldF.visit - visit)
            cross = oldF.touchIndex == t.index ? m * 0.2 : m
        }
        path.backCross *= cross
        // Nintype tests the new path's own last arrival and the finger's new arrival against this arrival
        // (always equal, so those two terms never apply); the live one is measured from the parent's last
        // arrival when this one comes before the parent's latest.
        var a: Float = 1, c: Float = 1
        if arrival < parent.maxArrival { a = NinPath.backTravel(parent.lastArrival - arrival, strict: false) }
        if arrival < parent.maxArrival { c = NinPath.strictBack(parent.maxArrival - arrival) }
        a = powf(a, literalW.0); c = powf(c, literalW.0)
        path.backSame *= a
        path.updateSubscore(parent.backCross * parent.backSame, path.backCross * path.backSame)
        if path.score < cut { return }
        path.backStrict *= c
        path.updateSubscore(parent.backStrict, path.backStrict)
        if path.score < cut { return }
        path.updateSubscore(parent.backSame, path.backSame)   // applied a second time, as in the binary
        if path.score < cut { return }
        // 5. revisits
        path.syncPointRevisitOn(p)
        path.syncPointRevisitMult()
        path.updateSubscore(parent.revisitMult, path.revisitMult)
        if path.score < cut { return }
        // 6. history and visitation
        path.history.append(NinHistory(point: p, key: trav.key, pos: trav.pos, touch: t.index, hand: hand,
                                       arrival: arrival, visit: visit, sameKey: sameKey))
        nf = path.fing(hand)
        nf.pos = trav.pos
        nf.pointPos = p.p
        nf.isKeyChange = p.isKeyChange
        path.setFing(hand, nf)
        if parent.letters == 0, !t.startedWithSearch { path.startMult *= 0.67 }
        path.markVisited(p, sameKey: sameKey)
        path.updateVisitation(arrival + 0.01, hand: hand, point: p)
        path.syncBalancedNovisit()
        path.updateSubscore(parent.b4 * parent.b8, path.b4 * path.b8)
        if path.score < cut { return }
        // 7. double letters
        var f: Float = 1, count = 1
        let owner = p.owner ?? p
        if sameKey {
            if sameTouch {
                let dl = owner.dl
                if !params.slideStopMeansDoubleLetter {
                    let lit: Float = literal ? 0.36 : 1
                    if p.flags & 0x1800 == 0x1000 { f = dl + (1 - dl) * lit * 0.85; count = Int(dl + (1 - dl) * 2) } else { count = 1 }
                    // The last letter came from this hand (lastfing's +0x11 is its hand).
                    if (parent.lastHand == 0 ? hand : parent.lastHand) == hand { f *= dl + (1 - dl) * lit * 0.65; count = Int(dl + (1 - dl) * 2) }
                    if owner.dl > 0.01 { f *= 1.9; count = Int(owner.dl * 2 + 1) }
                    if p.g == lastF.lastGeneric + 1 { f *= 0.25; count = 2 }
                } else if dl > 0.01 { f = 2.35; count = Int(dl * 2 + 1) }
            } else {
                // Between the two touches' points (+0x20), not their keys (the same key here).
                let vx = Float(oldF.pointPos.x - p.p.x) / board.keyW, vy = Float(oldF.pointPos.y - p.p.y) / (board.keyH * 4)
                f = 1.15 - 0.35 * hypotf(vx, vy); count = 2
            }
        }
        path.dlMean.add(f, max(count, 1))
        path.updateSubscore(parent.dlMean.mean, path.dlMean.mean)
        if path.score < cut { return }
        // 8. slide-versus
        var penalty: Float = 0
        let sameFinger = (parent.lastHand == 0 ? hand : parent.lastHand) == hand   // lastfing is oldF
        var classicRan = false
        if !sameKey, sameTouch, oldF.point != nil {
            let v = CGVector(dx: trav.pos.x - p.p.x, dy: trav.pos.y - p.p.y)
            let len = Float(hypot(v.dx, v.dy))
            if len > 8 {
                var w = CGVector(dx: oldF.pos.x - p.p.x, dy: oldF.pos.y - p.p.y)
                var len2 = Float(hypot(w.dx, w.dy))
                if len2 < 10 { w = CGVector(dx: p.base.x - p.p.x, dy: p.base.y - p.p.y); len2 = 10 }
                let cosv = Float(v.dx * w.dx + v.dy * w.dy) / (len * len2)
                if len > len2 * 0.85, cosv > 0.7 { return }        // the key lies back where the finger came from
            }
            // An important point must leave forward: its departure direction against the move from the last point.
            if p.important {
                let m = unit(p.p.x - oldF.pointPos.x, p.p.y - oldF.pointPos.y)
                if Float(m.dx * p.depDir.dx + m.dy * p.depDir.dy) < 0.01 { return }
            }
            path.recordSlideVS(from: oldF, to: path.fing(hand), lead: p.lead1, keyFrom: oldF.pos, keyTo: trav.pos, neo: false,
                               weight: sameFinger ? 2 : 1, penalty: &penalty)
            if penalty > 1 { return }
            classicRan = sameFinger
        }
        if lastF.point != nil, !classicRan, trav.key != lastF.lastKey {
            path.recordSlideVS(from: lastF, to: path.fing(hand), lead: p.lead1, keyFrom: lastF.pos, keyTo: trav.pos, neo: false, weight: 1, penalty: &penalty)
            if penalty > 1 { return }
        }
        path.syncClassicSlideVS()
        path.updateSubscore(parent.classicSV, path.classicSV)
        if path.score < cut { return }
        for (target, w) in owner.slideVS { path.recordHistoricNeoSlideVS(target: target, weight: w, lead: p.lead1, penalty: &penalty) }
        path.syncNeoSlideVS()
        path.updateSubscore(parent.neoSV, path.neoSV)
        if path.score < cut { return }
        // 9. additive costs and letter strength
        var score = parent.score - c0 - penalty
        if score < cut { return }
        _ = score
        let tp = p.timePenalty(arrival)
        score = parent.score - c0 - penalty - tp
        if score < cut { return }
        path.firstCost = c0
        path.additive += -tp - penalty - c0
        let s = trav.score
        if s < 0 { return }
        path.strength.add(powf(s / 6, 0.4), 1)
        path.updateSubscore(parent.strength.mean, path.strength.mean)
        if path.score < cut { return }
        // 10. queue and finish
        if trie.children(path.node).count > 0 {
            path.determineScoreForHeuristics()
            if path.score >= cut { pushQueue(path) }
        }
        var end: Int? = path.node
        for k in suffixKeys { end = end.flatMap { trie.child($0, k) } }
        if let end, trie.isWord(end) {
            for entry in trie.wordsAt(end) {
                let fin = NinPath(copy: path)
                fin.word = entry.word
                fin.wordCount = entry.count
                fin.updateVisitation(9e9, hand: hand, point: nil)
                fin.determineFinalScore()
                regResult(fin)
            }
        }
    }

    func regResult(_ path: NinPath) {
        guard path.final.isFinite else { return }
        if let old = results[path.word], old.final >= path.final { return }
        results[path.word] = path
    }

    func listResults(_ n: Int) -> [NinPath] {
        Array(results.values.sorted { $0.final > $1.final }.prefix(n))
    }
}

// MARK: - stats and buckets

final class NinStepStats {
    var count = 0, sum = 0.0, minScore: Float = 0, maxScore: Float = 0
    var qCount = 0, qMax: Float = 0, qMin: Float = 0
    var capacity = 36
    /// StepScoreStats +0x48: the queued paths above the threshold, lowest minScore first (Nintype's heap top),
    /// counted per letter string (+0x68); a string past the expansion cap widens the capacity (+0x98).
    var kept: [NinPath] = []
    var wordCount: [String: Int] = [:]
    var dupes = 0
    var threshold: Float = 0
    var cutoff: Float = 0
    func recordArrival(_ s: Float) {
        if count == 0 { minScore = s; maxScore = s } else { minScore = min(minScore, s); maxScore = max(maxScore, s) }
        count += 1; sum += Double(s)
    }
    func recordQueue(_ p: NinPath, cap: Int) {
        let s = p.score
        if qCount == 0 { qMax = s; qMin = s } else { qMax = max(qMax, s); qMin = min(qMin, s) }
        qCount += 1
        if p.minScore > threshold {
            let at = kept.firstIndex { $0.minScore > p.minScore } ?? kept.count
            kept.insert(p, at: at)
            let w = p.keysString
            let old = wordCount[w] ?? 0
            wordCount[w] = old + 1
            if old >= cap { dupes += 1 }
            if kept.count >= capacity + dupes {
                var evicted: NinPath?
                while let low = kept.first {
                    let lw = low.keysString, c = wordCount[lw] ?? 0
                    if kept.count <= capacity + dupes && c <= cap { break }
                    if c > cap { dupes -= 1 }
                    wordCount[lw] = c - 1
                    evicted = kept.removeFirst()
                }
                threshold = evicted?.minScore ?? kept.first?.minScore ?? threshold
            }
        }
        cutoff = max(threshold * 0.75, qMax * 0.25)
    }
}

struct NinBucket {
    var allowance: Int
    var steps = 0
    private var heap: [NinPath] = []
    init(allowance: Int) { self.allowance = allowance }
    mutating func push(_ p: NinPath) {
        heap.append(p)
        var i = heap.count - 1
        while i > 0 { let pr = (i - 1) / 2; if heap[pr].score >= heap[i].score { break }; heap.swapAt(pr, i); i = pr }
    }
    mutating func maybeTakeTop() -> NinPath? {
        guard steps < allowance, !heap.isEmpty else { return nil }
        let top = heap[0]
        heap[0] = heap[heap.count - 1]; heap.removeLast()
        var i = 0
        while true {
            let l = 2 * i + 1, r = l + 1
            var m = i
            if l < heap.count, heap[l].score > heap[m].score { m = l }
            if r < heap.count, heap[r].score > heap[m].score { m = r }
            if m == i { break }
            heap.swapAt(i, m); i = m
        }
        return top
    }
}
