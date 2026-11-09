//
//  NTTouch.swift
//  AkkharaKit
//
//  One finger contact, down to up, as Nintype's Mootouch sees it: the points
//  with their times, and what can be told from them (a tap, speed, how long
//  the finger lingered). Taps arrive as one-point strokes.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct NTTouch {
    let id: Int
    let points: [CGPoint]
    let times: [Double]

    init(stroke: SwipeStroke, id: Int) {
        self.id = id
        points = stroke.points
        times = stroke.times
    }

    var start: Double { times.first ?? 0 }
    var end: Double { times.last ?? 0 }

    /// Nintype's `isSimpleTap`: little movement and a short contact. Movement is the farthest
    /// the finger got from where it landed, at most 1.2 key widths; the duration curve
    /// (0.07 s:1 ... 0.2 s:0.1) must still be at least 0.5.
    private static let tapDuration = NTCurve([(0.07, 1), (0.1, 0.5), (0.15, 0.3), (0.2, 0.1)])
    func isSimpleTap(keyPitch: CGFloat) -> Bool {
        guard let first = points.first else { return false }
        let travel = points.map { SwipePath.distance(first, $0) }.max() ?? 0
        return travel <= 1.2 * keyPitch && Self.tapDuration(end - start) >= 0.5
    }

    /// Key widths per second at each point (the first repeats the second).
    func speeds(keyPitch: CGFloat) -> [CGFloat] {
        guard points.count > 1, keyPitch > 0 else { return points.map { _ in 0 } }
        var out: [CGFloat] = [0]
        for i in 1 ..< points.count {
            let dt = max(times[i] - times[i - 1], 0.001)
            out.append(SwipePath.distance(points[i], points[i - 1]) / CGFloat(dt) / keyPitch)
        }
        out[0] = out[1]
        return out
    }

    /// Time the finger stayed within 0.3 key widths of point `index`, as `SwipePath.dwells` does.
    func dwellSeconds(at index: Int, keyPitch: CGFloat) -> Double {
        guard points.indices.contains(index) else { return 0 }
        let near = { (i: Int) in SwipePath.distance(self.points[i], self.points[index]) <= keyPitch * 0.3 }
        var low = index, high = index
        while low > 0, near(low - 1) { low -= 1 }
        while high < points.count - 1, near(high + 1) { high += 1 }
        return times[high] - times[low]
    }

    /// Nintype's `estimateCharCount`: how many letters a dwell stands for, from d = 2 x dwell
    /// (0.1 -> 0.6, 0.2 -> 1, 0.4 -> 2). The notes' floor from travel speed is not applied.
    // ponytail: the notes' travel floor (>= 90 px -> 1.0) needs Nintype's pixel scale; add if doubled letters under-fire.
    static func charCount(dwell: Double) -> Double {
        let d = 2 * dwell
        if d > 0.4 { return 2 }
        if d > 0.2 { return 1 + (d - 0.2) / 0.2 }
        if d > 0.1 { return 0.6 + (d - 0.1) * 4 }
        return d / 0.1 * 0.6
    }

    func charCountEvidence(at index: Int, keyPitch: CGFloat) -> Double {
        Self.charCount(dwell: dwellSeconds(at: index, keyPitch: keyPitch))
    }
}
