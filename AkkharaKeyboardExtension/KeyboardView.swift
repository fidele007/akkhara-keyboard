//
//  KeyboardView.swift
//  AkkharaKeyboardExtension
//
//  Renders a KeyboardGrid as rows of proportionally-sized KeyButtons and
//  forwards key events to its delegate.
//

import UIKit

final class KeyboardView: UIView {

    weak var delegate: KeyButtonDelegate?

    private var buttonRows: [[KeyButton]] = []
    private let theme: KeyboardTheme

    // Half-gaps, applied as an inset on each side of a key's cell. Measured off
    // the iOS 26 iPhone keyboard: 7.4pt between keys horizontally, 11pt between
    // rows.
    private let keyGapX: CGFloat = 3.7
    private let keyGapY: CGFloat = 5.5

    init(theme: KeyboardTheme) {
        self.theme = theme
        super.init(frame: .zero)
        backgroundColor = theme.plate
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Built button rows per cache key, so switching pages (notably the
    /// shift revert after every shifted character) reuses views instead of
    /// recreating ~30 buttons on the main thread mid-typing.
    private var cachedRows: [String: [[KeyButton]]] = [:]

    /// Buttons from a replaced grid whose touch was still in progress when the
    /// page switched (fast rollover typing, or a long-press being held). They
    /// stay in the hierarchy — removing a view mid-touch cancels its touch and
    /// drops the key — and are removed when their touch finishes.
    private var retiredButtons: [KeyButton] = []

    /// Show a layout. Pass a `cacheKey` unique to the grid's content
    /// (language + page + return-key label) to reuse previously built buttons.
    func setGrid(_ grid: KeyboardGrid, cacheKey: String? = nil) {
        buttonRows.forEach { row in
            row.forEach { button in
                if button.isTracking {
                    if !retiredButtons.contains(where: { $0 === button }) {
                        retiredButtons.append(button)
                    }
                } else {
                    button.removeFromSuperview()
                }
            }
        }
        if let cacheKey, let cached = cachedRows[cacheKey] {
            buttonRows = cached
            cached.forEach { $0.forEach { addSubview($0) } }
        } else {
            buttonRows = grid.map { row in
                row.map { key -> KeyButton in
                    let button = KeyButton(key: key, theme: theme)
                    button.delegate = delegate
                    addSubview(button)
                    return button
                }
            }
            if let cacheKey {
                cachedRows[cacheKey] = buttonRows
            }
        }
        // Switching back to a cached page mid-touch can re-adopt a retired
        // button; it's part of the live grid again.
        retiredButtons.removeAll { button in
            buttonRows.contains { row in row.contains { $0 === button } }
        }
        setNeedsLayout()
    }

    /// Called by a KeyButton when its touch ends or is cancelled; removes it
    /// if a page switch retired it while the touch was in progress.
    func keyButtonDidFinishTouch(_ button: KeyButton) {
        guard let index = retiredButtons.firstIndex(where: { $0 === button }) else { return }
        retiredButtons.remove(at: index)
        button.removeFromSuperview()
    }

    /// Drawn over the keys while swipe typing; never hit-tested.
    private let swipeTrail = SwipeTrailView()

    /// Extend the swipe trail, in this view's coordinate space.
    func extendSwipeTrail(with points: [CGPoint]) {
        if swipeTrail.superview == nil { addSubview(swipeTrail) }
        // Keys added by a later page switch would otherwise cover it.
        bringSubviewToFront(swipeTrail)
        swipeTrail.add(points)
    }

    /// Whether a key other than `button` has a touch in progress — rollover
    /// typing, where the next key goes down before the last finger lifts.
    func hasTouch(besides button: KeyButton) -> Bool {
        (buttonRows.joined() + retiredButtons).contains { $0 !== button && $0.isTracking }
    }

    /// A new finger is down: any other key's swipe was a thumb sliding as it
    /// lifted, not a word. See `KeyButton.abandonSwipe`.
    func abandonSwipes(besides button: KeyButton) {
        for other in buttonRows.joined() + retiredButtons where other !== button {
            other.abandonSwipe()
        }
    }

    func clearSwipeTrail() {
        swipeTrail.clear()
    }

    /// Touches landing in the gaps between keys (or the side margins of a
    /// centered row) hit-test to this view and would be silently dropped —
    /// a major cause of missed presses during fast typing. Route them to the
    /// nearest key instead, so the whole keyboard surface is tappable like
    /// the system keyboard.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        let result: UIView?
        if view === self || (view as? KeyButton).map({ letter(of: $0) != nil }) == true,
           let target = likelyLetterButton(at: point) {
            result = target
        } else if view === self, bounds.contains(point) {
            result = nearestButton(to: point) ?? view
        } else {
            result = view
        }
        func name(_ view: UIView?) -> String {
            (view as? KeyButton)?.logName ?? (view === self ? "gap" : view.map { "\(type(of: $0))" } ?? "nil")
        }
        TouchLog.add(String(format: "hit (%.0f,%.0f) on %@ → %@", point.x, point.y, name(view), name(result)))
        return result
    }

    /// How often each letter continues the word being typed, asked as a tap
    /// lands; nil or empty when the letters should keep their drawn shapes.
    var nextLetterCounts: (() -> [Unicode.Scalar: Int]?)?

    /// The letter key a tap on or between letters means once the word so far
    /// is weighed in (see `KeyTargeting`); nil without odds to weigh.
    private func likelyLetterButton(at point: CGPoint) -> KeyButton? {
        guard let counts = nextLetterCounts?(), !counts.isEmpty else { return nil }
        var buttons: [Unicode.Scalar: KeyButton] = [:]
        var keyCounts: [Unicode.Scalar: Int] = [:]
        for button in buttonRows.joined() {
            guard let letter = letter(of: button) else { continue }
            buttons[letter] = button
            // A key is as likely as the characters it types: tapped, and
            // flicked to its sub-label (a Khmer key's SHIFT character).
            let flicked = button.key.subLabel?.unicodeScalars.first.flatMap { counts[$0] } ?? 0
            keyCounts[letter] = (counts[letter] ?? 0) + flicked
        }
        let pitch = SwipeDecoder.pitch(of: buttons.values.map(\.center))
        return KeyTargeting.letter(at: point, keys: buttons.mapValues(\.frame), counts: keyCounts, pitch: pitch)
            .flatMap { buttons[$0] }
    }

    /// The lowercase letter `button` types, if it types a single letter.
    private func letter(of button: KeyButton) -> Unicode.Scalar? {
        guard case .character(let text) = button.key.action, case let scalars = text.lowercased().unicodeScalars,
              scalars.count == 1, let letter = scalars.first, CharacterSet.letters.contains(letter) else { return nil }
        return letter
    }

    private func nearestButton(to point: CGPoint) -> KeyButton? {
        var best: KeyButton?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for row in buttonRows {
            for button in row {
                // Squared distance from the point to the button's frame
                // (zero when inside).
                let dx = max(button.frame.minX - point.x, 0, point.x - button.frame.maxX)
                let dy = max(button.frame.minY - point.y, 0, point.y - button.frame.maxY)
                let distance = dx * dx + dy * dy
                if distance < bestDistance {
                    bestDistance = distance
                    best = button
                }
            }
        }
        return best
    }

    /// Centres of the character keys, in the same row-major order as
    /// `SwipeLexicon.characterKeys(in:)`.
    ///
    /// The two orderings MUST agree — a key's position in this array IS its
    /// key index to the decoder. Both filter with
    /// `SwipeLexicon.isCharacterKey(_:)` for exactly that reason; do not
    /// replace either with a local predicate.
    func characterKeyCentres() -> [CGPoint] {
        buttonRows.flatMap { $0 }
            .filter { SwipeLexicon.isCharacterKey($0.key) }
            .map(\.center)
    }

    /// The centre of each single-letter key, by its lowercase letter.
    func letterKeyCentres() -> [Unicode.Scalar: CGPoint] {
        var centres: [Unicode.Scalar: CGPoint] = [:]
        for button in buttonRows.joined() {
            if let letter = letter(of: button) { centres[letter] = button.center }
        }
        return centres
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        swipeTrail.frame = bounds
        guard !buttonRows.isEmpty else { return }

        // Inset by a half-gap so the outermost keys sit a FULL gap from the
        // screen edge once each cell is inset again below. Without this the
        // edge margin comes out at half the gap between keys; iOS keeps the
        // two equal (measured 7.7pt at the edge against 7.4pt between keys).
        let content = bounds.insetBy(dx: keyGapX, dy: 0)
        let rowHeight = bounds.height / CGFloat(buttonRows.count)
        for (rowIndex, row) in buttonRows.enumerated() {
            let totalFraction = row.reduce(0) { $0 + $1.key.gapBefore + $1.key.width + $1.key.gapAfter }
            // Center rows that don't fill the full width (e.g. the a–l row).
            let sideMargin = content.width * (max(0, 100 - totalFraction) / 100) / 2
            var x = content.minX + sideMargin
            let y = CGFloat(rowIndex) * rowHeight
            for button in row {
                x += content.width * (button.key.gapBefore / 100)
                let width = content.width * (button.key.width / 100)
                let cell = CGRect(x: x, y: y, width: width, height: rowHeight)
                button.frame = cell.insetBy(dx: keyGapX, dy: keyGapY)
                x += width + content.width * (button.key.gapAfter / 100)
            }
        }
    }
}

// Opts the keyboard into the system key-click sound (played via
// UIDevice.playInputClick(), honouring the user's "Keyboard Clicks" setting).
// UIKit only checks the controller's root input view, not its subviews, so this
// must be installed as `inputView` (see KeyboardViewController.loadView).
final class ClickingInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }

    // TEMPORARY (TouchLog): where a lost tap disappears. Every touch the
    // system delivers to the keyboard hit-tests here first.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        TouchLog.add(String(format: "root hit (%.0f,%.0f) in %.0fx%.0f → %@", point.x, point.y,
                            bounds.width, bounds.height, view.map { "\(type(of: $0))" } ?? "nil"))
        return view
    }

    private var loggedSize: CGSize = .zero
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != loggedSize else { return }
        loggedSize = bounds.size
        TouchLog.add(String(format: "root size %.0fx%.0f", bounds.width, bounds.height))
    }
}

/// TEMPORARY (TouchLog): sees every touch delivered to the keyboard before
/// any key does, and never claims one.
final class TouchWatcher: UIGestureRecognizer {
    private let label: String

    init(_ label: String) {
        self.label = label
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            let point = touch.location(in: view)
            TouchLog.add(String(format: "%@ began %@ (%.0f,%.0f) lag=%dms on %@", label, KeyButton.logID(touch),
                                point.x, point.y, KeyButton.lag(touch),
                                (touch.view as? KeyButton)?.logName ?? touch.view.map { "\(type(of: $0))" } ?? "nil"))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { TouchLog.add("\(label) ended \(KeyButton.logID(touch))") }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { TouchLog.add("\(label) cancelled \(KeyButton.logID(touch))") }
    }
}
