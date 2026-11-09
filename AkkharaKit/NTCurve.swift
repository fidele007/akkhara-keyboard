//
//  NTCurve.swift
//  AkkharaKit
//
//  Nintype's FastCurveMapper: piecewise-linear, clamped at the ends. The
//  knots are the ones recovered in research/nintype-two-finger-notes.md.
//

import Foundation

struct NTCurve {
    let knots: [(x: Double, y: Double)]

    init(_ knots: [(Double, Double)]) { self.knots = knots.map { (x: $0.0, y: $0.1) } }

    func callAsFunction(_ x: Double) -> Double {
        guard let first = knots.first, let last = knots.last else { return 0 }
        if x <= first.x { return first.y }
        if x >= last.x { return last.y }
        for (a, b) in zip(knots, knots.dropFirst()) where x <= b.x {
            return a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
        }
        return last.y
    }
}
