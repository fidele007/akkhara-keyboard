//
//  KeyAlternatesPopup.swift
//  AkkharaKeyboardExtension
//
//  The row of characters shown while a key with alternates is held. Drawing
//  only — which item is under the finger is decided by KeyAlternates, in
//  AkkharaKit, so the rule stays testable.
//

import UIKit

final class KeyAlternatesPopup: UIView {

    let items: [String]
    private var labels: [UILabel] = []
    private let theme: KeyboardTheme

    /// Item under the finger, or nil when it has wandered off the popup.
    private(set) var selectedIndex: Int?

    /// True when the popup grows leftwards (key near the right edge), so item 0
    /// is drawn rightmost.
    var isReversed = false

    init(items: [String], theme: KeyboardTheme) {
        self.items = items
        self.theme = theme
        super.init(frame: .zero)

        backgroundColor = theme.popupBackground
        layer.cornerRadius = 8
        layer.masksToBounds = true
        layer.borderWidth = 1 / UIScreen.main.scale
        layer.borderColor = theme.subLabelText.withAlphaComponent(0.4).cgColor

        for item in items {
            let label = UILabel()
            label.text = item
            label.textAlignment = .center
            label.textColor = theme.keyText
            label.font = KeyboardFont.current.font(for: item, size: 24)
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.6
            addSubview(label)
            labels.append(label)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Width needed for `items`, clamped so a long popup still fits the keyboard.
    static func preferredWidth(itemCount: Int, keyWidth: CGFloat, maxWidth: CGFloat) -> CGFloat {
        min(max(keyWidth, 40) * CGFloat(itemCount), maxWidth)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !labels.isEmpty else { return }
        let itemWidth = bounds.width / CGFloat(labels.count)
        for (index, label) in labels.enumerated() {
            let slot = isReversed ? labels.count - 1 - index : index
            label.frame = CGRect(x: CGFloat(slot) * itemWidth, y: 0,
                                 width: itemWidth, height: bounds.height)
        }
    }

    /// Highlight the item under `point` (in this view's coordinates).
    func updateSelection(at point: CGPoint) {
        // Vertical slack: the finger sits below the popup while choosing, so
        // only horizontal position decides, within a generous band.
        let inBand = point.y > -bounds.height && point.y < bounds.height * 2.5
        selectedIndex = inBand
            ? KeyAlternates.index(forX: point.x, width: bounds.width,
                                  count: labels.count, reversed: isReversed)
            : nil
        for (index, label) in labels.enumerated() {
            label.backgroundColor = (index == selectedIndex) ? theme.keyHighlight : .clear
        }
    }

    var selectedItem: String? {
        guard let selectedIndex else { return nil }
        return items[selectedIndex]
    }
}
