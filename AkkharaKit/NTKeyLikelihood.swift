//
//  NTKeyLikelihood.swift
//  AkkharaKit
//
//  How likely a touch point was meant for a key, as Nintype's addTraversal
//  works it out: a forgiving distance (stretched along the finger's motion,
//  vertical misses mostly excused), then speed curves, where a fast finger is
//  less sure and a nearly stopped one is strong evidence.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

private let speedCurve = NTCurve([(0.5, 1), (0.7, 0.95), (1, 0.9), (1.5, 0.8), (2, 0.7), (3, 0.65)])
private let slowBoost = NTCurve([(0, 1), (0.1, 1.15), (0.2, 1.3), (0.33, 1.9), (0.5, 3)])

/// 0 ... 1. `speed` is in key widths per second; `heading` is the finger's unit direction, nil when still.
func ntKeyLikelihood(point: CGPoint, key: CGPoint, keyPitch: CGFloat, heading: CGVector?, speed: CGFloat) -> Double {
    var dx = point.x - key.x, dy = point.y - key.y
    if let h = heading {
        // A finger overshoots and cuts corners along its heading, rarely across it (see
        // SwipeDecoder.Weights.along): 0.2 of that miss counts.
        let along = dx * h.dx + dy * h.dy
        dx -= 0.8 * along * h.dx
        dy -= 0.8 * along * h.dy
    }
    // Vertical dead zone of 0.3 key heights (a key's height is taken as the pitch).
    // ponytail: SwipeDecoder's notes say this lost on human-like swipes in the Current engine; kept as Nintype has it, benchmark decides.
    let dead = min(abs(dy), 0.3 * keyPitch)
    dy = dy > 0 ? dy - dead : dy + dead
    let distance = Double(hypot(dx, dy) / max(keyPitch, 1))
    guard distance < 4 else { return 0 }
    let radius = 1.2
    let base = max(0, min(1, (radius - distance) / radius))
    // ponytail: the notes give the slow-finger curve's input no name; slowness 0.5 at rest falling to 0 at 2 key widths/s.
    let slowness = max(0, 0.5 - 0.25 * Double(speed))
    return min(1, base * speedCurve(Double(speed)) * slowBoost(slowness))
}
