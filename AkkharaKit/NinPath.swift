//
//  NinPath.swift
//  AkkharaKit
//
//  Nintype's PredPath, ported (research/nintype-port-spec.md: "Path score", "Branching",
//  "Helpers"): one partial word in the search, its per-finger state and its score as a product
//  of multipliers.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct NinFing {
    var point: NinPoint?          // +0x40
    var previous: NinPoint?       // +0x48
    var lastGeneric = -1          // +0x14
    var lastKey = -1              // +0x15
    var touchIndex = -1           // +0x13
    var letters = 0               // +0x16
    var handPos = 0               // +0x28 visitation position
    var handIndex = 0             // +0x29
    /// +0x30 / +0x38: PredPath's constructor stores bits that read as ~0.008 s; Nintype's clock is system
    /// uptime, so that is long before any touch. Our touch times start near 0, so "long before" is explicit.
    var arrival = -1e9
    var visit = -1e9
    var pos = CGPoint.zero        // +0x0 trav position of the last letter
    var pointPos = CGPoint.zero   // +0x20
    var isKeyChange = false
    var hand = 0
}

struct NinHistory {
    let point: NinPoint
    let key: Int
    let pos: CGPoint
    let touch: Int
    let hand: Int
    let arrival: Double
    let visit: Double
    let sameKey: Bool
}

final class NinPath {
    unowned let search: NinSearch
    var node = 0
    var letters = 0               // +0x42
    var lettersAdvanced = 0       // +0x43
    var skipped = 0               // +0x44
    /// Set by PathSearch::step when the path is expanded: how many times paths with these letters were stepped
    /// (+0x140) and how many paths of this length were stepped so far (+0x144). canAdvanceEx skips only early.
    var prefixSteps = 0
    var lengthSteps = 0
    var sameRevisits = 0          // +0x45
    var genericRevisits = 0       // +0x46
    var keys: [Int] = []
    var word = ""
    var wordCount = 0
    var sameKeySameTouch = false

    var score: Float = 0          // +0x8c
    var minScore: Float = 0       // +0x88
    var additive: Float = 0       // +0x80
    var firstCost: Float = 0      // +0x84 / +0x168
    var startMult: Float = 1      // +0x90
    var dlMean = NinSummable()    // +0x94
    var strength = NinSummable()  // +0x9c
    var linkMean = NinSummable()  // +0xa4
    var b0: Float = 1, b4: Float = 1, b8: Float = 1
    var visitation: Float = 1     // +0xc4
    var backSame: Float = 1       // +0xc8
    var backCross: Float = 1      // +0xcc
    var backStrict: Float = 1     // +0xd0
    var notLong: Float = 1        // +0xd4
    var route: Float = 1          // +0xe8
    var revisitMult: Float = 1    // +0xec
    var classicList = NinWeighted(), neoList = NinWeighted()
    var classicSV: Float = 1      // +0xf8
    var neoSV: Float = 1          // +0x104
    var skipMult: Float = 1       // +0x170
    var final: Float = -.infinity
    var prior: Float = 1

    var lastArrival: Double       // +0x58
    var maxArrival: Double        // +0x60
    var maxOwnerFocusEnd: Double  // +0x68
    var maxGeneric: Float = 0     // +0x50
    var genericPos = 0            // +0x4e
    var overallPos = 0            // +0x4b
    var lastHand = 0              // +0x1d0
    var history: [NinHistory] = []
    var visited: UInt64 = 0
    private var fings = [NinFing(), NinFing(hand: 1), NinFing(hand: 2)]

    init(search: NinSearch) {
        self.search = search
        lastArrival = search.base; maxArrival = search.base; maxOwnerFocusEnd = search.base
    }

    init(copy o: NinPath) {
        search = o.search; node = o.node; letters = o.letters; lettersAdvanced = o.lettersAdvanced
        skipped = o.skipped; sameRevisits = 0; genericRevisits = 0
        keys = o.keys; word = o.word; wordCount = o.wordCount
        score = o.score; minScore = o.score; additive = o.additive; firstCost = o.firstCost
        startMult = o.startMult; dlMean = o.dlMean; strength = o.strength; linkMean = o.linkMean
        b0 = o.b0; b4 = o.b4; b8 = o.b8; visitation = o.visitation
        backSame = o.backSame; backCross = o.backCross; backStrict = o.backStrict
        notLong = o.notLong; route = o.route; revisitMult = o.revisitMult
        classicList = o.classicList; neoList = o.neoList; classicSV = o.classicSV; neoSV = o.neoSV
        skipMult = o.skipMult
        lastArrival = o.lastArrival; maxArrival = o.maxArrival; maxOwnerFocusEnd = o.maxOwnerFocusEnd
        maxGeneric = o.maxGeneric; genericPos = o.genericPos; overallPos = o.overallPos; lastHand = o.lastHand
        history = o.history; visited = o.visited; fings = o.fings
    }

    func fing(_ h: Int) -> NinFing { fings[h == 2 ? 2 : 1] }
    func setFing(_ h: Int, _ f: NinFing) { fings[h == 2 ? 2 : 1] = f }

    var keysString: String { keys.map(String.init).joined(separator: ",") }

    // updateHeuristicsSubscore
    func updateSubscore(_ old: Float, _ new: Float) {
        minScore = min(minScore, score)
        if old != 0 { score *= new / old } else { score = new == 0 ? score : score }
        minScore = min(minScore, score)
    }

    // syncRouteCoverageHeuristics
    func syncRouteCoverage() {
        let cov = search.nodeCoverage(node)
        route = powf(max(cov, 0), letters < 4 ? 2.7 : 3.7)
        if letters > 2, search.maxCoverage > 0, cov / search.maxCoverage < 0.84 { route = 0.001 }
    }

    static let notLongCurve = NinCurve([(1, 1), (2, 0.93), (3, 0.85), (3.5, 0.5), (5, 0.3), (10, 0.1)])
    func syncNotLongEnough() {
        let L = search.predictedLength
        let potential = letters + Int(search.trie.longestBelow[node])
        let f = (maxGeneric + 1) / max(L, 0.0001)
        let remaining = L * (1 - f)
        let deficit = max(0, remaining - Float(potential - lettersAdvanced))
        notLong = NinPath.notLongCurve(deficit)
    }

    static let skipCurve = NinCurve([(0, 1), (0.1, 0.85), (0.142857, 0.75), (0.166667, 0.6), (0.2, 0.4), (0.33, 0.2), (0.5, 0.05), (0.6, 0)])
    func multForCharSkip(_ k: Int, _ n: Float) -> Float {
        let m = NinPath.skipCurve(Float(k) / max(n, 1))
        return search.literal && k != 0 ? m * 0.35 : m
    }
    func syncSkipScore() {
        guard skipped > 0 else { return }
        let n = min(Float(letters + Int(search.trie.longestBelow[node])), search.predictedLength)
        skipMult = powf(multForCharSkip(skipped, n), 1.7)
    }

    func syncPointRevisitOn(_ p: NinPoint) {
        for h in history.suffix(4) {      // Nintype checks the last four entries
            if h.point === p { sameRevisits += 1 }
            if h.point.g == p.g { genericRevisits += 1 }
        }
    }
    static let sameRev: [Float] = [1, 0.98, 0.96, 0.92]
    static let genRev: [Float] = [1, 0.94, 0.9, 0.86]
    func syncPointRevisitMult() {
        var m = sameRevisits < 4 ? NinPath.sameRev[sameRevisits] : 0.89
        if !search.overlapsFound { m *= genericRevisits < 4 ? NinPath.genRev[genericRevisits] : 0.84 }
        if sameRevisits > 0, search.generic.count < 3 { m *= 0.78 }
        revisitMult = m
    }

    func hasVisited(_ p: NinPoint) -> Bool {
        let i = p.important ? p.g : p.ownerG
        return i >= 0 && i < 64 && visited & (1 << UInt64(i)) != 0
    }
    func justVisited(_ p: NinPoint) -> Bool { history.last?.point === p }

    func markVisited(_ p: NinPoint, sameKey: Bool) {
        let i = p.important ? p.g : p.ownerG
        guard i >= 0, i < 64, fing(p.hand).handPos <= i else { return }   // behind this hand's visitation: no mark
        visited |= 1 << UInt64(i)
        if i < search.generic.count {
            let q = search.generic[i]
            if p.important {                  // the visited point, not the generic one at its index
                if let n = q.nextInTouch, abs(q.w4a0 - 1) > 0.003 { linkMean.add(q.w4a0, 2) ; _ = n }
                if let pr = q.prevInTouch, abs(q.w49c - 1) > 0.003 { linkMean.add(q.w49c, 2) ; _ = pr }
            }
        }
        linkMean.add(1, 1)
    }

    static let lookback1 = NinCurve([(70, 0.13), (120, 0.28)])
    static let lookback2 = NinCurve([(2, 0), (5, 1)])
    func lookback(_ t: Double) -> Float {
        let c1 = NinPath.lookback1(search.wpm)
        let g = search.timeToGen.get(Float(t - search.base))
        let c2 = NinPath.lookback2(g)
        return c1 * c2 + (1 - c2) * 0.13
    }

    func updateVisitation(_ t: Double, hand: Int, point: NinPoint?) {
        var f1 = fing(1), f2 = fing(2)
        var i = min(f1.handPos, f2.handPos)
        let lb = Double(lookback(t))
        while i < search.generic.count {
            let q = search.generic[i]
            if point != nil && t < q.focusEnd { break }
            let qh = q.hand == 2 ? 2 : 1
            let pos = qh == 2 ? f2.handPos : f1.handPos
            var passed = pos <= i
            if point != nil, passed, qh != hand { passed = q.winStart <= t - lb }
            if passed {
                if i < 64, visited & (1 << UInt64(i)) == 0 {
                    // A neighbour in the touch only dampens the miss once it has been visited itself.
                    func seen(_ n: NinPoint?) -> Bool { n.map { $0.g >= 0 && $0.g < 64 && visited & (1 << UInt64($0.g)) != 0 } ?? false }
                    var w: Float = 1
                    if seen(q.nextInTouch) { w = q.w498; if q.flags & 0x800 != 0 { w *= q.w490 } }
                    if seen(q.prevInTouch) { w *= q.w494 }
                    b0 *= (1 - w) + w * q.novisit
                }
                if qh == 1 { f1.handPos = i + 1 } else { f2.handPos = i + 1 }
            }
            i += 1
        }
        setFing(1, f1); setFing(2, f2)
    }

    static let bnC1 = NinCurve([(50, 1), (120, 0.6)])
    static let bnC2 = NinCurve([(5, 1), (8, 0.5), (12, 0.2)])
    static let bnC3 = NinCurve([(2, 0), (4, 0.5), (6, 1)])
    func syncBalancedNovisit() {
        let c1 = NinPath.bnC1(search.wpm), c2 = NinPath.bnC2(search.predictedLength), c3 = NinPath.bnC3(Float(letters))
        b4 = powf(b0, search.literalW.1 * c1 * ((1 - c3) + c2 * c3))
    }

    // MARK: slide-versus

    static let neoWeight = NinCurve([(0.4, 0.1), (1, 0.7), (1.5, 1)])
    static let allowedAngle = NinCurve([(0.25, 35), (0.5, 28), (1, 16), (2, 7), (3, 4)])
    static let angleExp = NinCurve([(0.25, 0.1), (0.5, 0.2), (1, 0.5), (2, 0.8), (3, 1)])

    func recordSlideVS(from a: NinFing, to b: NinFing, lead: CGPoint, keyFrom: CGPoint, keyTo: CGPoint,
                       neo: Bool, weight w0: Float, penalty: inout Float) {
        let board = search.board
        // determineSlideDiffs
        let diff1: CGVector, diff2: CGVector
        // Point and lead differences apart only when neither end is a key-change point, or the start is one and
        // the end is a point of another touch; otherwise both are the point difference.
        let split = (!a.isKeyChange && !b.isKeyChange) || (a.isKeyChange && !b.isKeyChange && a.touchIndex != b.touchIndex)
        if !split {
            diff1 = CGVector(dx: b.pointPos.x - a.pointPos.x, dy: b.pointPos.y - a.pointPos.y); diff2 = diff1
        } else {
            diff1 = CGVector(dx: b.pointPos.x - a.pointPos.x, dy: b.pointPos.y - a.pointPos.y)
            diff2 = CGVector(dx: lead.x - a.pointPos.x, dy: lead.y - a.pointPos.y)
        }
        let key = CGVector(dx: keyTo.x - keyFrom.x, dy: keyTo.y - keyFrom.y)
        let d1 = Float(hypot(diff1.dx, diff1.dy)), d2 = Float(hypot(diff2.dx, diff2.dy)), d3 = Float(hypot(key.dx, key.dy))
        if d3 < 4 { return }
        var weight = w0
        if neo { weight *= NinPath.neoWeight(board.unitDist(.zero, CGPoint(x: diff1.dx, y: diff1.dy))) }
        let m = max(board.unitKey * 1.5, d3)
        let r1 = max(board.unitKey * 1.5, d1), r2 = max(board.unitKey * 1.5, d2)
        var r = (abs(r1 - m) <= abs(r2 - m) ? r1 : r2) / m
        if r >= 1 { r = max(0, min(1, 2 - r)) }
        let lengthMult = powf(r, 0.1)
        var mult: Float
        if d1 >= 4 {
            var cosv = Float(diff1.dx * key.dx + diff1.dy * key.dy) / (d1 * d3)
            cosv = max(cosv, d2 > 0 ? Float(diff2.dx * key.dx + diff2.dy * key.dy) / (d2 * d3) : -1)
            let ang = acosf(max(-1, min(1, cosv))) * 180 / .pi
            let rel = d1 / board.unitKey
            let allowed = NinPath.allowedAngle(rel)
            let excess = max(0, ang - allowed)
            let a2 = ang * 0.25 + excess * 0.75
            if cosv >= 0 {
                mult = powf(max(0, ninSgnPow(cosf(a2 * .pi / 180), 2.3)), NinPath.angleExp(rel))
            } else if !neo {
                penalty += weight * 10
                return
            } else { mult = 0.2 }
        } else { mult = 0.4 }
        if neo { neoList.add(lengthMult * mult, weight) } else { classicList.add(lengthMult * mult, weight) }
    }

    func recordHistoricNeoSlideVS(target: NinPoint, weight: Float, lead: CGPoint, penalty: inout Float) {
        guard target.important, hasVisited(target) else { return }
        // The latest history entry at the target's generic index (an important point's own, a key-change
        // point's owner's), as Nintype searches it.
        guard let entry = history.last(where: { ($0.point.important ? $0.point.g : $0.point.ownerG) == target.g }),
              let cur = history.last else { return }
        if entry.key == cur.key { return }
        var a = NinFing(); a.pointPos = target.p; a.isKeyChange = target.isKeyChange; a.touchIndex = entry.touch
        var b = NinFing(); b.pointPos = cur.point.p; b.isKeyChange = cur.point.isKeyChange; b.touchIndex = cur.touch
        recordSlideVS(from: a, to: b, lead: lead, keyFrom: entry.pos, keyTo: cur.pos, neo: true, weight: weight, penalty: &penalty)
    }

    func syncClassicSlideVS() { classicSV = powf(classicList.mean, 3.8) }
    func syncNeoSlideVS() { neoSV = powf(neoList.mean, 3.6) }

    // MARK: scores

    static let modeMult: [Float] = [1, 0.96, 0.8]

    func determineScoreForHeuristics() {
        let L = search.predictedLength
        // The binary subtracts PredPath +0x84 here, which stays 0 (c0 is already in `additive`).
        var s = (L - Float(letters)) * 0.4 + (additive + 10 + Float(letters) * 2.2)
        if s > 0 {
            s *= startMult * strength.mean * dlMean.mean * backSame * backCross * backStrict * b4 * b8 * classicSV * 1 * route * revisitMult * neoSV * notLong * skipMult * NinPath.modeMult[0]
        }
        score = s
    }

    static let ppsckCurve = NinCurve([(600, 1), (1000, 0.5), (1400, 0.1), (1900, 0)])
    func ppsck() -> Float {
        guard !history.isEmpty else { return 1 }
        var s: Float = 0
        for h in history {
            if h.point.isKeyChange, !h.point.multitouching { s += NinPath.ppsckCurve(h.point.minSpeed) } else { s += 1 }
        }
        return powf(s / Float(history.count), 0.4)
    }

    func sameLetterSamePoint() -> Float {
        guard !search.params.slideStopMeansDoubleLetter, sameKeySameTouch else { return 1 }
        // A doubled vowel is the rarer reading: A, E, I, O and U keep 0.56, other letters 0.86.
        var m: Float = keys.last.map { search.params.vowelKeys.contains($0) } == true ? 0.56 : 0.86
        if let p = fing(lastHand).point { let o = p.owner ?? p; m = o.dl + m * (1 - o.dl) }
        return m
    }

    func syncSmoothVisitation() {
        let n = search.generic.count
        var v = [Float](repeating: 0, count: n)
        // Every visited point, a key-change one at its owner's index; the neighbours are the generic point's there.
        for h in history {
            let i = h.point.important ? h.point.g : h.point.ownerG
            guard i >= 0, i < n else { continue }
            let c = h.point.cov4a4
            v[i] = max(v[i], c)
            let q = search.generic[i]
            if let nx = q.nextInTouch, nx.g >= 0, nx.g < n, abs(q.w498 - 1) > 0.01 { v[nx.g] = max(v[nx.g], (1 - q.w498) * c) }
            if let pr = q.prevInTouch, pr.g >= 0, pr.g < n {
                if abs(q.w494 - 1) > 0.01 { v[pr.g] = max(v[pr.g], (1 - q.w494) * c) }
                if pr.flags & 0x800 != 0 { v[pr.g] = max(v[pr.g], (1 - pr.w490) * c) }
            }
        }
        var sum: Float = 0, cnt = 0
        for (i, q) in search.generic.enumerated() {
            if q.flags & 0x400 != 0 { v[i] = -1 }
            if abs(q.novisit - 1) > 0.001, q.flags & 0x400 == 0 { cnt += 1; sum += v[i] + q.novisit * (1 - v[i]) }
        }
        visitation = powf(cnt > 0 ? sum / Float(cnt) : 1, 4.2)
    }

    func determineFinalScore() {
        var s = additive + 10        // minus PredPath +0x84, which stays 0 (c0 is already in `additive`)
        syncSmoothVisitation()
        if s > 0 {
            let ratio = Float(abs(maxOwnerFocusEnd - search.base + 0.6) / (search.last - search.base + 0.6))
            s *= startMult * ratio * strength.mean * dlMean.mean * backSame * backCross * backStrict * visitation * linkMean.mean * b8 * revisitMult * ppsck() * unicodeCompat() * classicSV * neoSV * sameLetterSamePoint() * multForCapTap() * NinPath.modeMult[0]
            if skipped != 0 { skipMult = multForCharSkip(skipped, Float(letters)); s *= skipMult }
        }
        // word prior
        var p = Float(search.trie.byte(wordCount)) / 255
        p = min(max(p, 0.001), 1)
        if p >= 0.04 {
            var pr = (1 - search.wordMult) + p * search.wordMult
            if let r = search.chainRatio(word) { pr = r * 1.1 + (1 - r) * pr }
            prior = powf(pr, search.params.priorExponent)
        } else { prior = 0.01 }
        final = s * prior
        score = final
    }

    /// determineUnicodeCompatibilityScore: a dictionary word with accented Latin letters reached through
    /// their base keys loses by the number of mismatches (0:1, 1:0.7, 2:0.4, 3:0.2). Khmer has no such keys.
    static let unicodeCurve = NinCurve([(0, 1), (1, 0.7), (2, 0.4), (3, 0.2)])
    func unicodeCompat() -> Float {
        var n = 0
        for ch in word where ch.isLetter && ch.isASCII == false {
            let base = String(ch).folding(options: .diacriticInsensitive, locale: nil)
            if base != String(ch), base.allSatisfy(\.isASCII) { n += 1 }
        }
        return n == 0 ? 1 : NinPath.unicodeCurve(Float(n))
    }

    /// multForCapTap: in literal (all-taps) mode a word the dictionary capitalises (not all caps) gets 1.4.
    func multForCapTap() -> Float {
        guard search.literal, let f = word.first, f.isUppercase, word != word.uppercased() else { return 1 }
        return 1.4
    }

    // back-travel curves
    static let backTouchCurve = NinCurve([(0, 1), (0.02, 0.8), (0.04, 0.6), (0.1, 0.4), (0.2, 0.3), (0.5, 0.1), (1, 0.05), (2, 0.01), (4, 0.004)])
    static let backTravelCurve = NinCurve([(0, 1), (0.02, 0.98), (0.04, 0.93), (0.1, 0.5), (0.2, 0.3), (0.5, 0.1), (1, 0.05), (2, 0.01), (4, 0.004)])
    static let strictCurve = NinCurve([(0, 1), (0.02, 0.96), (0.04, 0.93), (0.1, 0.91), (0.2, 0.89), (0.5, 0.86), (1, 0.83), (2, 0.8), (4, 0.75)])
    static func backTouch(_ d: Double) -> Float { backTouchCurve(Float(d)) }
    static func backTravel(_ d: Double, strict: Bool) -> Float { backTravelCurve(Float(strict ? d : d - 0.1)) }
    static func strictBack(_ d: Double) -> Float { strictCurve(Float(d)) }
}
