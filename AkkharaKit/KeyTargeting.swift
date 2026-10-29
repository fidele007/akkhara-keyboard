//
//  KeyTargeting.swift
//  AkkharaKit
//
//  The system keyboard's hidden key targets: the keys look fixed, but a tap
//  near the edge between two letters goes to the one the word more likely
//  continues with (th + a tap on the e|w edge types e). Taps well inside a
//  key always type that key.
//

#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

enum KeyTargeting {

    /// How far past its own edge a letter can claim a tap, in key pitches:
    /// across the gap and a few points into its neighbour, whose middle
    /// stays its own whatever the odds, so a word the dictionary doesn't know
    /// can still be typed. KeyTargetingTests.testTargetingCutsTypos: 0.3 more
    /// than halved wrong letters in common words, for about one more in a
    /// hundred in unknown ones; 0.4 gained little more and cost three.
    static let reach: CGFloat = 0.3

    /// The odds given to a letter no known word continues with, so a tap
    /// squarely on it is never overruled by the Gaussian alone.
    static let floor = 0.005

    /// The letter a tap at `point` means: the one whose centre explains the
    /// tap best (a Gaussian of `LatinRanker.tapSpread`) times how likely it
    /// is next (`counts`), among the letters within `reach` of the tap. Nil
    /// when no letter is within reach (a tap in a side margin).
    static func letter(at point: CGPoint, keys: [Unicode.Scalar: CGRect],
                       counts: [Unicode.Scalar: Int], pitch: CGFloat) -> Unicode.Scalar? {
        let total = Double(counts.values.reduce(0, +))
        let sigma = LatinRanker.tapSpread * Double(pitch)
        var best: (letter: Unicode.Scalar, score: Double)?
        for (letter, frame) in keys where frame.insetBy(dx: -reach * pitch, dy: -reach * pitch).contains(point) {
            let dx = Double(point.x - frame.midX), dy = Double(point.y - frame.midY)
            let odds = total > 0 ? max(Double(counts[letter] ?? 0) / total, floor) : 1
            let score = log(odds) - (dx * dx + dy * dy) / (2 * sigma * sigma)
            if best.map({ score > $0.score }) ?? true { best = (letter, score) }
        }
        return best?.letter
    }
}
