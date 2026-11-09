//
//  NTTimeline.swift
//  AkkharaKit
//
//  Every finger's points on one shared axis, as Nintype's PathSearch keeps
//  them: which hand each touch is, how far into the word each point sits (its
//  soft index), and how likely the word's next letter is to come from one
//  point after another. Same-finger order is strict; across fingers it is
//  loose, so a finger may lead or trail the other by a few tenths of a second.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

enum NTHand { case left, right }

struct NTPoint {
    let touch: Int
    let index: Int
    let position: CGPoint
    let time: Double
    let hand: NTHand
    var softIndex: Double
}

struct NTTimeline {
    let touches: [NTTouch]
    let keyPitch: CGFloat
    /// Every touch's points in time order.
    let points: [NTPoint]
    private let touchByID: [Int: NTTouch]

    /// Hands as `syncTouchLRNess` assigns them: by start time, the first unassigned touch is left
    /// when its mean x is in the left half, and every unassigned touch overlapping it in time gets
    /// the other hand. Ties in start time break on x, then id, so the result never depends on input order.
    init(touches: [NTTouch], boardWidth: CGFloat, keyPitch: CGFloat) {
        self.touches = touches
        self.keyPitch = keyPitch
        touchByID = Dictionary(touches.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let meanX = { (t: NTTouch) in t.points.map(\.x).reduce(0, +) / CGFloat(max(t.points.count, 1)) }
        let ordered = touches.sorted { ($0.start, meanX($0), $0.id) < ($1.start, meanX($1), $1.id) }
        var hand: [Int: NTHand] = [:]
        for touch in ordered where hand[touch.id] == nil {
            let mine: NTHand = meanX(touch) < boardWidth / 2 ? .left : .right
            hand[touch.id] = mine
            for other in ordered where hand[other.id] == nil && other.start <= touch.end && touch.start <= other.end {
                hand[other.id] = mine == .left ? .right : .left
            }
        }

        // Soft index: progress through the word in letters, which is what Nintype's curves and
        // lookahead are written in. Each finger's movement adds its arc length over `letterLength`,
        // a tap adds one letter, summed in time order.
        // ponytail: Nintype's per-point weights (+0x360) are not recovered; arc length is the simplest monotone estimate.
        var raw: [(touch: Int, index: Int, position: CGPoint, time: Double, step: Double)] = []
        for touch in touches {
            let tap = touch.isSimpleTap(keyPitch: keyPitch)
            for (i, point) in touch.points.enumerated() {
                let step = tap ? (i == 0 ? 1 : 0) : (i == 0 ? 0 : Double(SwipePath.distance(touch.points[i - 1], point) / (Self.letterLength * max(keyPitch, 1))))
                raw.append((touch.id, i, point, touch.times[i], step))
            }
        }
        raw.sort { ($0.time, $0.touch, $0.index) < ($1.time, $1.touch, $1.index) }
        var progress = 0.0
        points = raw.map { r in
            progress += r.step
            return NTPoint(touch: r.touch, index: r.index, position: r.position, time: r.time,
                           hand: hand[r.touch] ?? .right, softIndex: progress)
        }
    }

    /// Key widths of finger travel that stand for one letter (neighbouring letters sit 1 to 3 apart).
    // ponytail: a constant; Nintype derives progress per point. Tune on the benchmark.
    static let letterLength: CGFloat = 2

    // MARK: - Link weights (considerAddingNextStep)

    static func sameTimeWeight(_ dt: Double) -> Double {
        dt > 0.03 ? 1.0 : dt > 0 ? 0.76 : dt > -0.03 ? 0.4 : 0.1
    }

    static func crossTimeWeight(_ dt: Double) -> Double {
        dt > -0.05 ? 1.0 : dt > -0.15 ? 0.8 : dt > -0.30 ? 0.6 : 0.1
    }


    /// Letters a finger may skip ahead; Nintype derives it per point from weights.
    // ponytail: fixed at 2 (its weight sum reaches 1.98); derive per point if long jumps misbehave.
    private static let allowance = 2.0

    /// How much the word's next letter coming from `b` after `a` is worth, 0 when it cannot be.
    func linkWeight(from a: NTPoint, to b: NTPoint) -> Double {
        let dt = b.time - a.time, delta = b.softIndex - a.softIndex
        if a.touch == b.touch {
            guard b.index > a.index else { return 0 }
            // ponytail: Nintype also scales by a curve of soft-index delta (peak 1 letter); with arc-length progress a
            // long leg between two letters reads as several, so only the time weight is used.
            return Self.sameTimeWeight(dt)
        }
        if dt > 0.34, delta > Self.allowance { return 0 }
        if let other = touchByID[b.touch], other.end < a.time - 0.16, abs(delta) > 3 { return 0 }
        // ponytail: Nintype scales by a curve of soft-index delta (peak +1); arc-length progress overstates fast long legs,
        // so only a coarse gate is kept. Restore the curve with a visit-based soft index.
        guard delta > -4, delta < 6 else { return 0 }
        return Self.crossTimeWeight(dt)
    }
}
