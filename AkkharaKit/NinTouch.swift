//
//  NinTouch.swift
//  AkkharaKit
//
//  The Nintype port's touch model: Mootouch and MooTouchPoint (research/nintype-port-spec.md,
//  "Touch recording", "Visit points", "Release", "Slowness", "Dampening", "MooTouchPoint").
//  Units are Nintype pixels: our points times the screen scale. Field comments give the
//  iOS NinKeyboard offsets the spec uses.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Board geometry (Moopad::syncHeightStats)

struct NinBoard {
    /// Letter key centres in px, indexed like the lexicon's keys.
    let keyCentres: [CGPoint]
    let keyW: Float          // +0x33288: board width / 10
    let keyH: Float          // +0x33284: board height / 4
    let unitKey: Float       // +0x3328c: max(keyW, keyH)
    let hybridKey: Float     // +0x33290: (keyW + keyH) / 2
    let density: Float       // Nintype pixels per coordinate unit (our coordinates -> Nintype pixels)
    let uiScale: Float       // RoenGL +0x248: Nintype's UI scale, multiplying its touch thresholds
    let boardWidth: Float
    let minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat

    init(keyCentres points: [CGPoint], density: CGFloat, uiScale: CGFloat = 1) {
        let d = max(density, 0.1)
        self.uiScale = Float(max(uiScale, 0.1))
        keyCentres = points.map { CGPoint(x: $0.x * d, y: $0.y * d) }
        let pitch = Float(SwipeDecoder.pitch(of: keyCentres))
        keyW = pitch
        // Row spacing: the smallest gap between distinct row heights.
        let ys = Set(keyCentres.map { Int(($0.y).rounded()) }).sorted()
        var row = pitch * 1.3
        if ys.count > 1 { row = Float(zip(ys, ys.dropFirst()).map { $1 - $0 }.min() ?? Int(row)) }
        keyH = max(row, 1)
        unitKey = max(keyW, keyH)
        hybridKey = (keyW + keyH) / 2
        self.density = Float(d)
        minX = (keyCentres.map(\.x).min() ?? 0) - CGFloat(keyW) / 2
        maxX = (keyCentres.map(\.x).max() ?? 0) + CGFloat(keyW) / 2
        minY = (keyCentres.map(\.y).min() ?? 0) - CGFloat(keyH) / 2
        maxY = (keyCentres.map(\.y).max() ?? 0) + CGFloat(keyH) / 2
        boardWidth = Float(maxX - minX)
        let w = CGFloat(keyW) / 2, h = CGFloat(keyH) / 2
        var bands: [(lo: CGFloat, hi: CGFloat, minX: CGFloat, maxX: CGFloat)] = []
        for (y, keys) in Dictionary(grouping: keyCentres, by: { Int($0.y.rounded()) }) {
            let xs: [CGFloat] = keys.map { $0.x }
            let cy = CGFloat(y)
            bands.append((lo: cy - h, hi: cy + h, minX: (xs.min() ?? 0) - w, maxX: (xs.max() ?? 0) + w))
        }
        rows = bands
    }

    /// Each key row's vertical band and horizontal extent (MooBoard rows, +0x38/+0x3c and +0x64/+0x68).
    private var rows: [(lo: CGFloat, hi: CGFloat, minX: CGFloat, maxX: CGFloat)] = []

    func unitDist(_ a: CGPoint, _ b: CGPoint) -> Float { Float(hypot(a.x - b.x, a.y - b.y)) / unitKey }
    func hybridDist(_ a: CGPoint, _ b: CGPoint) -> Float { Float(hypot(a.x - b.x, a.y - b.y)) / hybridKey }

    /// MooBoard::clampCoveragePos: keep a position inside the key area.
    func clamp(_ p: CGPoint) -> CGPoint {
        let y = min(max(p.y, minY), maxY)
        guard let row = rows.first(where: { $0.lo <= y.rounded(.towardZero) && y.rounded(.towardZero) < $0.hi }) else {
            return CGPoint(x: p.x, y: y)        // between rows: x stays as it is
        }
        return CGPoint(x: min(max(p.x, row.minX), row.maxX), y: y)   // x within that row's keys
    }

    /// The key a position is on (nearest centre within the board), -1 off the board.
    func keyAt(_ p: CGPoint) -> Int {
        guard p.x >= minX - 1, p.x <= maxX + 1, p.y >= minY - 1, p.y <= maxY + 1 else { return -1 }
        var best = -1, bestD = CGFloat.greatestFiniteMagnitude
        for (i, c) in keyCentres.enumerated() {
            let d = (c.x - p.x) * (c.x - p.x) + (c.y - p.y) * (c.y - p.y)
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    /// Emkey::calculate_coverage_score.
    static let coverageCurve = NinCurve([(0.25, 1), (0.5, 0.8), (0.75, 0.4), (1, 0.25), (1.5, 0)])
    func coverageScore(_ a: CGPoint, _ b: CGPoint, _ key: CGPoint) -> Float {
        NinBoard.coverageCurve(min(unitDist(a, key), unitDist(b, key)))
    }
}

// MARK: - Point (MooTouchPoint)

struct NinTrav {
    var key: Int
    var pos: CGPoint
    var score: Float      // +0x10
    var coverage: Float = 1   // +0x14
}

final class NinPoint {
    unowned let touch: NinTouch
    var base = CGPoint.zero        // +0x0: previous point's P when created
    var anchor = CGPoint.zero      // +0x14c
    var p = CGPoint.zero           // +0x154
    var far = CGPoint.zero         // +0x15c
    var entry = CGPoint.zero       // +0x164: lag position when created
    var exit = CGPoint.zero        // +0x16c: lag position when closed
    var lead1 = CGPoint.zero       // +0x174
    var lead2 = CGPoint.zero       // +0x17c
    var leadDir = CGVector(dx: 1, dy: 0) // +0x184
    var depDir = CGVector.zero     // +0x18c
    var pTime = 0.0                // +0x198
    var focusStart = -1.0          // +0x1a0
    var focusPrev = -1.0           // +0x1a8
    var winStart = -1.0            // +0x1b0
    var winEnd = -1.0              // +0x1b8
    var focusEnd = 0.0             // +0x1c0
    var pathPx: Float = 0          // +0x1c8
    var pathUnits: Float = 0       // +0x1cc
    var stillDwell: Float = 0      // +0x1d0
    var dl: Float = 0              // +0x1e4: double-letter weight
    var slowNow = false            // +0x1e8
    var firstSample = -1, lastSample = -1, nearestSample = -1 // +0x1ec/+0x1f0/+0x1fc
    var flags: UInt16 = 0          // +0x2cc
    var runID: Int = 0             // +0x2ce
    var ratio: Float = 1           // +0x2d0
    var minSpeed: Float = 10000    // +0x2d4
    var radius: Float = 99999      // +0x2d8
    var age: Float = 0             // +0x2dc
    var dwell: Float = 0           // +0x2e0
    var speed: Float = 0           // +0x2b8 (px/ms)
    var speedLocked = false        // +0x2bc
    var angle: Float = 0           // +0x410
    var headingSector: Float = 0
    var multitouching = false      // +0x148
    var hand = 0                   // +0x2c4
    var key = -1                   // +0x3f8: key under the point when created
    var ownerG = 0                 // +0x414
    var g = -1                     // +0x418 generic index
    var overall = -1               // +0x41c
    var h = -1                     // +0x420 hand index
    var lookahead = 4              // +0x424
    var gLookahead = 4             // +0x428
    var gsi: Float = 0             // +0x42c generic soft index
    var otherSI: Float = 0         // +0x430
    var si: Float = 0              // +0x434
    var travs: [NinTrav] = []      // +0x438
    var travCache: [Float] = []    // +0x468
    var ckTravs: [NinTrav] = []    // +0x450
    var important = false          // +0x481
    var importance: Float = 0.0078125 // +0x484
    var novisit: Float = 1         // +0x488
    var revisit: Float = 1         // +0x48c
    var w490: Float = 1, w494: Float = 1, w498: Float = 1, w49c: Float = 1, w4a0: Float = 1
    var cov4a4: Float = 1          // +0x4a4
    // Next-step targets (receiveNTT): (point, trav index, weight).
    var ntSame: [(NinPoint, Int, Float)] = []
    var ntOther: [(NinPoint, Int, Float)] = []
    var ntSameEarliest = 0.0, ntOtherEarliest = 0.0
    var slideVS: [(NinPoint, Float)] = []
    // The links below are unowned(unsafe): their targets live in the touches' points/keyPoints/discarded
    // for the whole search, and `weak` gave every point a side table that made each retain/release slow
    // (most of the decode time on long swipes).
    unowned(unsafe) var owner: NinPoint?      // +0x10 (visitation point of a key-change point)
    unowned(unsafe) var prevGen: NinPoint?, nextGen: NinPoint?   // generic list +0x30/+0x38
    unowned(unsafe) var prevAll: NinPoint?, nextAll: NinPoint?   // all list +0x50/+0x58
    unowned(unsafe) var prevHandVisit: NinPoint?, nextHandVisit: NinPoint? // +0x40/+0x48
    unowned(unsafe) var prevHandAll: NinPoint?, nextHandAll: NinPoint?     // +0x60/+0x68
    unowned(unsafe) var prevInTouch: NinPoint?, nextInTouch: NinPoint?     // +0x20/+0x28
    var future: [NinPlanarCoverage] = []      // +0x100
    var futureOther: [NinPlanarCoverage] = [] // +0x118
    var dirCov = NinDirectionalCoverage()     // +0x228

    var isKeyChange: Bool { flags & 0x2000 != 0 }
    var isStop: Bool { flags & 0x8 != 0 }
    var isVisitation: Bool { important }

    init(touch: NinTouch) { self.touch = touch }

    // MARK: MooTouchPoint functions

    func syncAngle(prev: NinPoint, next: NinPoint) {
        let a = unit(p.x - prev.p.x, p.y - prev.p.y), b = unit(next.p.x - p.x, next.p.y - p.y)
        let c = max(-1, min(1, Float(a.dx * b.dx + a.dy * b.dy)))
        angle = acosf(c) * 180 / .pi
    }

    func determineDirection(prev: NinPoint) {
        var deg = Float(atan2(p.y - prev.p.y, p.x - prev.p.x)) * 180 / .pi
        if deg < 0 { deg += 360 }
        headingSector = (Float(Int((deg + 22.5) / 45)) * 45).truncatingRemainder(dividingBy: 360)
    }

    static func charCount(dwell: Float, flags: UInt16, angle: Float) -> Float {
        let d = dwell * 2
        var c: Float
        if d > 0.4 { c = 2 } else if d > 0.2 { c = (d - 0.2) / 0.2 + 1 } else if d > 0.1 { c = (d - 0.1) * 0.4 / 0.1 + 0.6 } else { c = d / 0.1 * 0.6 }
        if c <= 1, flags & 0x1800 != 0 { c = 1 }
        var floor: Float = 0
        if angle > 90 { floor = 1 } else if angle > 45 { floor = 0.6 } else if angle > 30 { floor = 0.34 }
        return max(c, floor)
    }

    func estimateCharCount() -> Float { NinPoint.charCount(dwell: dwell, flags: flags, angle: angle) }

    func importanceScore(forTap: Bool) -> Float {
        if isKeyChange { return forTap ? 1.5 : 0 }
        var s = max(0, min(dwell / 0.07, 5))
        if flags & 0x800 != 0 { s = max(s, 7) }      // the touch's first point always counts
        if flags & 0x1000 != 0 { s = max(s, 4.5) }   // and its current last point
        var fromAngle: Float = 0
        if angle > 90 { fromAngle = 6 } else if angle > 45 { fromAngle = 4.6 } else if angle > 30 { fromAngle = 3.34 }
        return max(s, fromAngle)
    }

    static let novisitCurve = NinCurve([(0, 1), (15, 0.99), (30, 0.95), (45, 0.9), (90, 0.6), (130, 0.3)])
    func novisitMultpen() -> Float {
        if flags & 0x400 != 0 { return 1 }
        if flags & 0x1800 != 0 { return 0.4 }
        if stillDwell > 0.11 { return 0.1 }
        if flags & 0x8 != 0 { return 0.1 }
        return NinPoint.novisitCurve(angle)
    }

    func revisitPenalty() -> Float {
        let r = dwell / 0.3
        var pen: Float = r < 0 ? 5 : (1 - min(r, 1)) * 5
        if angle > 90 { pen = min(pen, 2) } else if angle > 45 { pen = min(pen, 3.3) } else if angle > 30 { pen = min(pen, 4.5) }
        if pen >= 1.25, flags & 0x1800 != 0 { pen = 1.25 }
        return pen
    }

    func syncScores() {
        importance = importanceScore(forTap: false)
        if flags & 0x8 != 0 { importance = max(importance, 0.73) }
        important = importance > 0.7
        novisit = novisitMultpen()
        revisit = powf((revisitPenalty() / -5) * 0.5 + 1, 3)
    }

    func syncLeadPoints() {
        if isKeyChange { lead1 = p; lead2 = p; return }
        let m = CGPoint(x: (entry.x + exit.x) / 2, y: (entry.y + exit.y) / 2)
        let v = CGVector(dx: p.x - m.x, dy: p.y - m.y)
        lead1 = CGPoint(x: p.x + 0.25 * v.dx, y: p.y + 0.25 * v.dy)
        lead2 = CGPoint(x: p.x - 0.25 * v.dx, y: p.y - 0.25 * v.dy)
        let len = hypot(v.dx, v.dy)
        if len > 1 { leadDir = CGVector(dx: v.dx / len, dy: v.dy / len) }
    }

    /// a, b: the clamped position and anchor of this point, or of its owner for a key-change point (syncVisitationPoint).
    func syncCoverage(_ a: CGPoint, _ b: CGPoint, board: NinBoard) {
        if !isKeyChange {
            cov4a4 = 1
            let e: Float = flags & 0x800 != 0 ? 0.25 : 0.6
            for i in travs.indices { travs[i].coverage = powf(board.coverageScore(a, b, travs[i].pos), e) }
        } else {
            cov4a4 = board.coverageScore(a, a, board.clamp(p))
        }
    }

    func syncRoughness(prev: NinPoint) {
        let dt = Float(focusStart - prev.winEnd)          // from the previous point's window end (+0x1b8)
        if dt > 0.03 {
            speed = Float(hypot(p.x - prev.p.x, p.y - prev.p.y)) / dt / 1000
            if prev.speedLocked { prev.speed = speed }
        } else {
            speed = prev.flags & 0x800 != 0 ? 0 : prev.speed
        }
        if prev.flags & 0x800 != 0 { prev.speed = speed }  // the touch's first point takes the next one's speed
    }

    func syncStatesOnRelease(prev: NinPoint?, board: NinBoard) {
        if let prev {
            depDir = unit(p.x - prev.p.x, p.y - prev.p.y)
            if prev.flags & 0x800 != 0 { prev.depDir = depDir }   // the touch's first point (byte +0x2cd bit 3)
        }
        if flags & 0x1000 == 0 {
            if age >= 0.025 {
                if flags & 0x800 == 0 { return }
                if winEnd - winStart >= 0.025 { return }
            } else if flags & 0x800 == 0 {
                flags |= 0x400; syncScores(); return
            }
        } else {
            if flags & 0x800 != 0 { return }
            guard let prev else { return }
            if focusEnd - winStart >= 0.025 { return }
            if board.unitDist(p, prev.p) >= 0.8 { return }
        }
        flags |= 0x200
    }

    func populateTravCache() {
        guard travCache.isEmpty else { return }
        for t in travs {
            if t.key >= travCache.count { travCache += Array(repeating: 0, count: t.key + 1 - travCache.count) }
            travCache[t.key] = t.score / 6
        }
    }

    func timePenalty(_ t: Double) -> Float {
        if t < focusStart { return Float((focusStart - t) * 45) }
        if t > focusEnd { return Float((t - focusEnd) * 45) }   // from the end, not the start
        return 0
    }

    func probablyContains(_ key: Int, above s: Float) -> Bool { travs.contains { $0.key == key && $0.score > s } }

    func normalizeTravs(to s: Float) {
        let best = travs.map(\.score).max() ?? 0
        guard best > 0.001 else { return }
        for i in travs.indices { travs[i].score *= s / best }
    }

    func associateCK(_ trav: NinTrav) {
        if let i = ckTravs.firstIndex(where: { $0.key == trav.key }) {
            if trav.score > ckTravs[i].score { ckTravs[i] = trav }
        } else { ckTravs.append(trav) }
    }

    // considerSlideVSHist
    static let slideTimeCurve = NinCurve([(0.2, 1), (0.3, 0.9), (0.5, 0.7), (1, 0.4), (1.5, 0)])
    static let slideDistCurve = NinCurve([(2, 1), (3, 0.7), (5, 0.5)])
    func considerSlideVSHist(sameTouch: Bool, other: NinPoint, board: NinBoard) {
        guard other.important, important else { return }
        let dt = Float(focusStart - other.focusStart)
        guard dt >= 0, dt <= 1 else { return }
        var w = NinPoint.slideTimeCurve(dt) * NinPoint.slideDistCurve(board.hybridDist(p, other.p))
        if !sameTouch { w *= 0.5 }
        slideVS.append((other, w))
    }

    func nonGenericSoftIndexDistance(_ b: NinPoint) -> Float {
        if b.hand == hand { return b.si - si }
        let d1 = b.otherSI - si, d2 = b.si - otherSI
        return focusStart < b.focusStart ? max(d1, d2) : min(d1, d2)
    }
}

@inline(__always) func unit(_ dx: CGFloat, _ dy: CGFloat) -> CGVector {
    let l = hypot(dx, dy)
    return l > 0 ? CGVector(dx: dx / l, dy: dy / l) : .zero
}

// MARK: - Coverage records

struct NinPlanarCoverage {
    var values: [Float] = []
    var maxValue: Float = 0
    var tMin = 0.0, tMax = 0.0, hasTime = false
    var coverers: Float = 0

    mutating func record(_ key: Int, _ v: Float, _ t: Double) {
        if key >= values.count { values += Array(repeating: -1, count: key + 1 - values.count) }
        values[key] = max(values[key], v)
        maxValue = max(maxValue, v)
        if !hasTime { tMin = t; tMax = t; hasTime = true } else { tMin = min(tMin, t); tMax = max(tMax, t) }
    }

    func coverage(_ key: Int) -> Float { key < values.count && key >= 0 ? values[key] : -1 }
}

struct NinDirectionalCoverage {
    var bins: [Float] = []
    mutating func record(direction v: CGVector, tolerance: Float, weight: Float) {
        if bins.isEmpty { bins = Array(repeating: 0, count: 32) }
        let a = Float(atan2(v.dy, v.dx)) * 180 / .pi
        for k in 0 ..< 32 {
            var diff = Float(k) * 11.25 - a
            diff = diff.truncatingRemainder(dividingBy: 360)
            while diff >= 180 { diff -= 360 }
            while diff < -180 { diff += 360 }
            let f = powf(max(0, 1 - abs(diff) / tolerance), 1.2)
            bins[k] = max(bins[k], f * weight)
        }
    }
    mutating func record(_ other: NinDirectionalCoverage, weight: Float) {
        guard !other.bins.isEmpty else { return }
        if bins.isEmpty { bins = Array(repeating: 0, count: 32) }
        for k in 0 ..< 32 { bins[k] = max(bins[k], other.bins[k] * weight) }
    }
}
