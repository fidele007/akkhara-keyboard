//
//  TouchModel.swift
//  AkkharaKit
//
//  Where this user's taps land on each letter key, like iOS's per-user
//  typing model (TIKBUserModel): thumbs hit low, or toward the hand that
//  types, the same way every time. Learned from Latin words and Khmer runs
//  committed as tapped, it moves each key's centre to where the user aims,
//  for KeyTargeting and LatinRanker.tapChannel.
//

#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

struct TouchModel: Codable, Equatable {

    /// A key's mean tap offset from its drawn centre, in key pitches, over
    /// `count` taps.
    struct Offset: Codable, Equatable {
        var dx = 0.0, dy = 0.0, count = 0
    }

    /// By lowercase letter.
    private(set) var offsets: [String: Offset] = [:]

    /// Taps a key needs before its offset counts in full: fewer are shrunk
    /// toward the drawn centre (n / (n + prior)).
    static let prior = 20.0
    /// The mean follows the last this many taps or so, so it keeps up with a
    /// new grip or case.
    static let window = 200
    /// Taps farther than this from the drawn centre, in pitches, are likely
    /// aimed at another key and teach nothing.
    static let maxTap = 0.6
    /// The most a centre moves, in pitches: a key keeps its own middle.
    static let maxShift = 0.35

    /// Learn from a tap at `point` on the key `letter` drawn centred at `centre`.
    mutating func record(_ letter: Unicode.Scalar, tap point: CGPoint, centre: CGPoint, pitch: CGFloat) {
        guard pitch > 0 else { return }
        let dx = Double((point.x - centre.x) / pitch), dy = Double((point.y - centre.y) / pitch)
        guard dx * dx + dy * dy <= Self.maxTap * Self.maxTap else { return }
        var offset = offsets[String(letter), default: Offset()]
        offset.count = min(offset.count + 1, Self.window)
        let weight = 1 / Double(offset.count)
        offset.dx += (dx - offset.dx) * weight
        offset.dy += (dy - offset.dy) * weight
        offsets[String(letter)] = offset
    }

    /// How far to move the centre of `letter`'s key, in points.
    func shift(of letter: Unicode.Scalar, pitch: CGFloat) -> CGVector {
        guard let offset = offsets[String(letter)], offset.count > 0 else { return .zero }
        let trust = Double(offset.count) / (Double(offset.count) + Self.prior)
        func clamp(_ value: Double) -> CGFloat { CGFloat(max(-Self.maxShift, min(Self.maxShift, value * trust))) * pitch }
        return CGVector(dx: clamp(offset.dx), dy: clamp(offset.dy))
    }
}
