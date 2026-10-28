//
//  KeyAlternates.swift
//  AkkharaKit
//
//  The popup shown while a key is held: which characters it offers, and which
//  one the finger is currently over.
//
//  Pure geometry, no UIKit, so the selection rule is testable without a
//  keyboard — KeyButton owns only the drawing.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

enum KeyAlternates {

    /// What holding `key` offers, in display order.
    ///
    /// The sub-label comes first so that holding and releasing without moving
    /// still types what it always did; the alternates follow. A key with no
    /// sub-label (the English letters) leads with its own character instead,
    /// as the system keyboard's accent popup does.
    static func items(for key: Key) -> [String] {
        guard !key.alternates.isEmpty else { return key.subLabel.map { [$0] } ?? [] }
        return [key.subLabel ?? key.label] + key.alternates
    }

    /// Index of the item under `x` in a popup `width` wide holding `count`
    /// items, or nil when the point is outside the popup.
    ///
    /// Returning nil matters: a touch that wanders off the popup commits
    /// nothing rather than the nearest item, so a mis-started gesture types a
    /// wrong character.
    ///
    /// `reversed` is for popups on keys near the right edge, which grow
    /// leftwards so that item 0 still sits under the finger.
    static func index(forX x: CGFloat, width: CGFloat, count: Int,
                      reversed: Bool = false) -> Int? {
        guard count > 0, width > 0, x >= 0, x <= width else { return nil }
        let position = min(Int(x / (width / CGFloat(count))), count - 1)
        return reversed ? count - 1 - position : position
    }

    /// Where a popup of `width` should start, and whether it grows leftwards.
    ///
    /// Item 0 is always placed under the key, so holding and releasing without
    /// moving types the sub-label exactly as it did before popups existed.
    /// A key near the right edge flips the popup rather than sliding it, which
    /// would otherwise put a different item under the finger.
    static func layout(keyMidX: CGFloat, itemWidth: CGFloat, width: CGFloat,
                       containerWidth: CGFloat, margin: CGFloat = 2)
        -> (originX: CGFloat, reversed: Bool) {
        let rightwards = keyMidX - itemWidth / 2
        if rightwards + width <= containerWidth - margin {
            return (max(rightwards, margin), false)
        }
        let leftwards = keyMidX + itemWidth / 2 - width
        return (min(max(leftwards, margin), containerWidth - width - margin), true)
    }
}
