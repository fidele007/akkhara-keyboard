//
//  NinCurve.swift
//  AkkharaKit
//
//  The two curve types of the Nintype port (research/nintype-port-spec.md, "Helpers"):
//  FastCurveMapper (fixed knots, linear between them, clamped at the ends) and
//  CurveMapper (built at run time, interpolated, and extrapolated by getInterpolated).
//

import Foundation

/// FastCurveMapper: knots sorted by x; get(x) interpolates linearly and clamps to the first /
/// last y outside the range.
struct NinCurve {
    private let xs: [Float]
    private let ys: [Float]

    init(_ knots: [(Float, Float)]) {
        let sorted = knots.sorted { $0.0 < $1.0 }
        xs = sorted.map(\.0)
        ys = sorted.map(\.1)
    }

    func callAsFunction(_ x: Float) -> Float {
        guard !xs.isEmpty else { return 0 }
        // FastCurveMapper::get walks from the end: the last knot k with x_k < x opens the
        // segment [k, k+1]; past the last knot the last y; at or before the first, the first y.
        var k = xs.count - 1
        while k >= 0 {
            if xs[k] < x {
                if k == xs.count - 1 { return ys[k] }
                let f = (x - xs[k]) / (xs[k + 1] - xs[k])
                return f * ys[k + 1] + ys[k] * (1 - f)
            }
            k -= 1
        }
        return ys[0]
    }
}

/// CurveMapper: an ordered map x -> y filled at run time.
struct NinRunCurve {
    private(set) var xs: [Float] = []
    private(set) var ys: [Float] = []

    var isEmpty: Bool { xs.isEmpty }

    mutating func clear() { xs.removeAll(keepingCapacity: true); ys.removeAll(keepingCapacity: true) }

    /// operator()(x, y): sets the value at x (replacing an equal key).
    mutating func set(_ x: Float, _ y: Float) {
        var lo = 0, hi = xs.count
        while lo < hi { let m = (lo + hi) / 2; if xs[m] < x { lo = m + 1 } else { hi = m } }
        if lo < xs.count, xs[lo] == x { ys[lo] = y; return }
        xs.insert(x, at: lo); ys.insert(y, at: lo)
    }

    /// get(x): between neighbours linearly; outside the range the nearest end value; empty -> 0.
    func get(_ x: Float) -> Float {
        guard !xs.isEmpty else { return 0 }
        // first key > x
        var lo = 0, hi = xs.count
        while lo < hi { let m = (lo + hi) / 2; if xs[m] <= x { lo = m + 1 } else { hi = m } }
        if lo == xs.count { return ys[xs.count - 1] }
        if lo == 0 { return ys[0] }
        let f = (x - xs[lo - 1]) / (xs[lo] - xs[lo - 1])
        return f * ys[lo] + ys[lo - 1] * (1 - f)
    }

    func get(_ x: Float, orElse fallback: Float) -> Float { xs.isEmpty ? fallback : get(x) }

    /// getInterpolated(x): like get but extrapolates from the outermost two keys.
    func getInterpolated(_ x: Float) -> Float {
        guard !xs.isEmpty else { return 0 }
        if xs.count == 1 { return ys[0] }
        var lo = 0, hi = xs.count
        while lo < hi { let m = (lo + hi) / 2; if xs[m] <= x { lo = m + 1 } else { hi = m } }
        var a: Int, b: Int
        if lo == xs.count { a = xs.count - 2; b = xs.count - 1 }
        else if lo == 0 { a = 0; b = 1 }
        else { a = lo - 1; b = lo }
        let f = (x - xs[a]) / (xs[b] - xs[a])
        return f * ys[b] + ys[a] * (1 - f)
    }
}

/// sgnpow: power keeping the sign (Nintype applies pow to |v| and restores the sign).
@inline(__always) func ninSgnPow(_ v: Float, _ e: Float) -> Float {
    v >= 0 ? powf(v, e) : -powf(-v, e)
}

/// SummableFloat: count-weighted sum; mean is 1 when empty.
struct NinSummable {
    var count = 0
    var sum: Float = 0
    mutating func add(_ v: Float, _ n: Int) { count += n; sum += Float(n) * v }
    var mean: Float { count == 0 ? 1 : sum / Float(count) }
}

/// WeightedFloats: weighted mean, 1 when empty.
struct NinWeighted {
    var wsum: Float = 0
    var sum: Float = 0
    mutating func add(_ v: Float, _ w: Float) { wsum += w; sum += v * w }
    var mean: Float { wsum <= 0 ? 1 : sum / wsum }
}
