//
//  SwipePath.swift
//  AkkharaKit
//
//  Polyline geometry for swipe decoding: resampling a touch path to a fixed
//  number of points and measuring how far two such paths are from each other.
//
//  Deliberately free of UIKit and of any state — every function here is a
//  function of its arguments, so the decoder's geometry is unit-testable
//  without a keyboard, a simulator, or a database.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

enum SwipePath {

    /// Points every path is reduced to before comparison. Two paths can only
    /// be compared once both are resampled to this count.
    static let sampleCount = 32

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// Total arc length walked along `points`.
    static func length(of points: [CGPoint]) -> CGFloat {
        guard points.count > 1 else { return 0 }
        return zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    /// Resample to exactly `count` points spaced uniformly along the path's arc
    /// length. Both endpoints are preserved exactly, so a decoded word's first
    /// and last key stay anchored to where the finger actually started and
    /// stopped — which is what the decoder's pruning relies on.
    static func resample(_ points: [CGPoint], to count: Int = sampleCount) -> [CGPoint] {
        guard count > 0, let first = points.first, let last = points.last else { return [] }
        guard count > 1 else { return [first] }

        let total = length(of: points)
        // A stationary touch has no arc length to walk; every sample is the
        // same point. Guards the division below.
        guard total > 0 else { return Array(repeating: first, count: count) }

        let step = total / CGFloat(count - 1)
        var output: [CGPoint] = [first]
        var current = first
        var index = 1
        var carried: CGFloat = 0   // arc length banked toward the next sample

        while index < points.count && output.count < count {
            let next = points[index]
            let segment = distance(current, next)
            if carried + segment >= step {
                let t = (step - carried) / segment
                let sample = CGPoint(x: current.x + t * (next.x - current.x),
                                     y: current.y + t * (next.y - current.y))
                output.append(sample)
                current = sample
                carried = 0
            } else {
                carried += segment
                current = next
                index += 1
            }
        }

        // Floating-point drift can leave the output a sample or two short.
        while output.count < count { output.append(last) }
        // Pin the final sample: the drift above must never move the endpoint.
        output[count - 1] = last
        return output
    }

    /// Where the finger paused: a run of samples that stays within `radius` of where
    /// it started for longer than `from` seconds. A stationary finger sends no touch
    /// events at all, so a pause is often just a long gap between two samples.
    ///
    /// Strength grows linearly from 0 at `from` to 1 at `full`, so a longer pause
    /// is surer evidence of a doubled letter (Nintype's dwell is continuous too).
    /// `from` sits above the 0.17 s a finger lingered on a plain corner ("cow") in
    /// recorded device swipes; `full` is the old hard threshold.
    static func dwells(_ points: [CGPoint], times: [Double], radius: CGFloat,
                       from: Double = 0.12, full: Double = 0.28) -> [SwipeDwell] {
        guard points.count == times.count, points.count > 1 else { return [] }
        var found: [SwipeDwell] = []
        var start = 0
        while start < points.count - 1 {
            var end = start
            while end + 1 < points.count, distance(points[start], points[end + 1]) <= radius { end += 1 }
            let held = times[end] - times[start]
            if end > start, held > from {
                found.append(SwipeDwell(point: points[start], strength: CGFloat(min(1, (held - from) / (full - from)))))
                start = end + 1
            } else {
                start += 1
            }
        }
        return found
    }

    /// A swipe cut where the finger dipped into the space bar (Nintype's
    /// SpaceCompleter): each piece outside it is one word. A point counts as on
    /// the space bar past the top 30% of its height (or below it), so grazing
    /// its edge from a bottom-row letter does not split the word. Pieces
    /// shorter than `minLength` (a finger lifting just after leaving the bar)
    /// are dropped. `crossed` is false when the swipe never reached the bar;
    /// `endsOnSpace` is true when no word followed its last visit.
    /// How long after a lift a new swipe still continues the word (Nintype's
    /// absoluteAutospaceTimeLimit): f T + 0.25 s, at most 0.67 s but never under f T,
    /// where T is the user's typical pause before continuing a word and f Nintype's
    /// learned factor (NinAutospace). The 0.25 s starting pause gives 0.5 s.
    static func mergeWindow(typicalGap: Double, learned f: Double = 1) -> Double {
        let ft = f * max(0, typicalGap)
        return max(ft, min(0.67, ft + 0.25))
    }

    /// Time taken off the pause before a press `distance` key units (max of key width and row
    /// height) from the last lift (AutospaceModule::calculateTimingReductionBetweenTouches, one new
    /// touch): a press near the lift spot gets extra time to continue the word.
    static func mergeReduction(distance d: Double, typicalGap T: Double) -> Double {
        var r = Double(NintypeDecoder.reductionCurve(Float(d)))
        if d < 0.45 { r += 0.05 }
        return r * max(0, T) * 4
    }

    /// Whether a press `pause` seconds after the last lift, `distance` key units from it, continues
    /// the word (AutospaceModule::automergeAllowanceCheck).
    static func continuesWord(pause: Double, distance: Double, typicalGap: Double, learned f: Double = 1) -> Bool {
        pause - mergeReduction(distance: distance, typicalGap: typicalGap) < mergeWindow(typicalGap: typicalGap, learned: f)
    }

    /// Nintype's key unit for `continuesWord`: the larger of the key pitch and the row spacing.
    static func keyUnit(of centres: [CGPoint]) -> CGFloat {
        let pitch = SwipeDecoder.pitch(of: centres)
        let ys = Set(centres.map { Int($0.y.rounded()) }).sorted()
        let row = ys.count > 1 ? CGFloat(zip(ys, ys.dropFirst()).map { $1 - $0 }.min()!) : pitch * 1.3
        return max(pitch, row, 1)
    }

    /// `typical` moved a tenth of the way toward a pause the user just made before continuing a word.
    static func typicalGap(_ typical: Double, after gap: Double) -> Double { typical + (max(0, gap) - typical) * 0.1 }

    static let startingGap = 0.25

    typealias Piece = (points: [CGPoint], times: [Double])

    static func splitAtSpace(_ points: [CGPoint], times: [Double], space: CGRect, minLength: CGFloat)
        -> (pieces: [Piece], endsOnSpace: Bool, crossed: Bool) {
        let whole: [Piece] = [(points: points, times: times)]
        guard points.count == times.count, !space.isEmpty else { return (pieces: whole, endsOnSpace: false, crossed: false) }
        let onSpace = { (p: CGPoint) in p.x >= space.minX && p.x <= space.maxX && p.y >= space.minY + 0.3 * space.height }
        var pieces: [Piece] = []
        var current: Piece = (points: [], times: [])
        var crossed = false, wordAfterSpace = false
        func close() {
            if current.points.count > 1, length(of: current.points) >= minLength {
                pieces.append(current)
                wordAfterSpace = crossed
            }
            current = (points: [], times: [])
        }
        for (p, t) in zip(points, times) {
            if onSpace(p) {
                close()
                crossed = true
                wordAfterSpace = false
            } else {
                current.points.append(p); current.times.append(t)
            }
        }
        close()
        guard crossed else { return (pieces: whole, endsOnSpace: false, crossed: false) }
        return (pieces: pieces, endsOnSpace: !wordAfterSpace, crossed: true)
    }

    /// Mean point-to-point distance between two equal-length resampled paths,
    /// in whatever coordinate space they were sampled in.
    ///
    /// Mismatched lengths return `.greatestFiniteMagnitude` rather than
    /// trapping: the decoder scores this against every candidate, and one
    /// malformed template must lose, not crash the keyboard.
    static func locationDistance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
        guard a.count == b.count, !a.isEmpty else { return .greatestFiniteMagnitude }
        return zip(a, b).reduce(0) { $0 + distance($1.0, $1.1) } / CGFloat(a.count)
    }

    /// Translate the centroid to the origin and scale to unit RMS radius, so
    /// two paths of the same shape drawn at different places and sizes compare
    /// equal.
    static func normalized(_ points: [CGPoint]) -> [CGPoint] {
        guard !points.isEmpty else { return [] }
        let n = CGFloat(points.count)
        let cx = points.reduce(0) { $0 + $1.x } / n
        let cy = points.reduce(0) { $0 + $1.y } / n
        let centred = points.map { CGPoint(x: $0.x - cx, y: $0.y - cy) }
        let rms = sqrt(centred.reduce(0) { $0 + $1.x * $1.x + $1.y * $1.y } / n)
        guard rms > 0 else { return centred }
        return centred.map { CGPoint(x: $0.x / rms, y: $0.y / rms) }
    }

    /// Location distance after normalising both paths: a scale- and
    /// translation-invariant comparison of shape alone.
    static func shapeDistance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
        locationDistance(normalized(a), normalized(b))
    }
}

/// A place the finger paused, and how sure that pause is (0 ... 1).
struct SwipeDwell: Equatable {
    var point: CGPoint
    var strength: CGFloat
}
