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
    // The iPad keyboard's gaps are wider (measured ~13pt both ways).
    private var keyGapX: CGFloat { bounds.width > 600 ? 6.5 : 3.7 }
    private var keyGapY: CGFloat { bounds.width > 600 ? 6.5 : 5.5 }

    /// Hands the globe key's control to the controller, for the system's handler.
    var configureGlobe: ((UIControl) -> Void)?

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
                    if let globe = button.globeControl { configureGlobe?(globe) }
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

    /// Extend `button`'s finger's swipe trail, in this view's coordinate space.
    func extendSwipeTrail(with points: [CGPoint], from button: KeyButton) {
        if swipeTrail.superview == nil { addSubview(swipeTrail) }
        // zPosition, not subview order: a page switch re-adds the keys, and
        // the fading trail outlives the swipe that made it.
        swipeTrail.layer.zPosition = 1
        swipeTrail.add(points, finger: ObjectIdentifier(button))
        if let last = points.last { updateMagnifier(at: last) }
    }

    /// The key a swipe is passing over, popped up above the thumb like a tapped key's
    /// bubble, so the letter under the finger can be read while sliding.
    private var magnified: KeyButton?

    private func updateMagnifier(at point: CGPoint) {
        let key = buttonRows.joined().first { $0.frame.contains(point) }
        guard key !== magnified else { return }
        magnified?.hideSwipePreview()
        magnified = key
        key?.showSwipePreview()
    }

    func hideMagnifier() {
        magnified?.hideSwipePreview()
        magnified = nil
    }

    /// Whether a key other than `button` has a touch in progress — rollover
    /// typing, where the next key goes down before the last finger lifts.
    func hasTouch(besides button: KeyButton) -> Bool {
        (buttonRows.joined() + retiredButtons).contains { $0 !== button && $0.hasLiveTouch }
    }

    /// A key other than `button` has a finger down that landed apart from this
    /// one's (rollover typing). Fingers landing together are a two-thumb swipe.
    func hasForeignTouch(besides button: KeyButton) -> Bool {
        (buttonRows.joined() + retiredButtons).contains {
            $0 !== button && $0.hasLiveTouch && abs($0.touchBegan - button.touchBegan) > KeyButton.pairWindow
        }
    }

    /// A new finger is down: any other key's swipe was a thumb sliding as it
    /// lifted, not a word, and a held space bar types its space now, before
    /// the new key. See `KeyButton.abandonSwipe` and `commitHeldSpace`.
    func abandonSwipes(besides button: KeyButton) {
        for other in buttonRows.joined() + retiredButtons where other !== button {
            other.abandonSwipe()
            other.commitHeldSpace()
        }
    }

    struct SwipeSegment {
        let button: KeyButton; let path: [CGPoint]; let times: [TimeInterval]
        /// When the finger lifted (the samples stop at its last move, so a rest before lifting is otherwise lost).
        let lifted: TimeInterval
        /// The touch as it was, lift included, for the Nintype engine (it reads how long the finger rested).
        var touch: SwipeStroke {
            guard let last = path.last, let end = times.last, lifted > end else { return SwipeStroke(points: path, times: times) }
            return SwipeStroke(points: path + [last], times: times + [lifted])
        }
    }

    /// Strokes of fingers that lifted while another carried the word on.
    private var swipeSegments: [SwipeSegment] = []

    /// A word gesture is in progress on a key other than `button` and a new finger may continue it.
    func hasJoinableSwipe(besides button: KeyButton) -> Bool {
        (buttonRows.joined() + retiredButtons).contains {
            $0 !== button && $0.hasLiveTouch
                && ($0.isJoinableSwipe || ($0.isSwiping && abs($0.touchBegan - button.touchBegan) <= KeyButton.pairWindow))
        }
    }

    /// See `KeyButton.promoteIfWordLike`; before the new finger decides whether it joins.
    func promoteWordLikeSwipes(besides button: KeyButton) {
        for other in buttonRows.joined() + retiredButtons where other !== button { other.promoteIfWordLike() }
    }

    func hasSwipe(besides button: KeyButton) -> Bool {
        (buttonRows.joined() + retiredButtons).contains { $0 !== button && $0.isSwiping }
    }

    func stashSwipe(_ segment: SwipeSegment) { swipeSegments.append(segment) }

    /// One path from every finger's stroke: the newest finger down steers, so
    /// each stroke runs only until the next one lands (no zigzag while they overlap).
    /// How many fingers made the last swipe (those that only tapped included), and
    /// whether they took turns; for SwipeLog.
    private(set) var lastSwipeFingers = (count: 1, turns: false, tapTimes: [TimeInterval]())

    func mergedSwipe(ending last: SwipeSegment) -> (KeyButton, [CGPoint], [TimeInterval], taps: [CGPoint], strokes: [SwipeStroke], touches: [SwipeStroke]) {
        // A finger that only tapped names a letter; it doesn't steer.
        let pitch = last.button.bounds.width
        var tapSegments: [SwipeSegment] = []
        let (strokes, taps) = (swipeSegments + [last]).reduce(into: ([SwipeSegment](), [(point: CGPoint, time: TimeInterval)]())) { acc, segment in
            if let first = segment.path.first, let time = segment.times.first, SwipePath.length(of: segment.path) < pitch / 2 { acc.1.append((first, time)); tapSegments.append(segment) } else { acc.0.append(segment) }
        }
        let all = (strokes.isEmpty ? [last] : strokes).sorted { ($0.times.first ?? 0) < ($1.times.first ?? 0) }
        swipeSegments = []
        var path: [CGPoint] = [], times: [TimeInterval] = []
        // Fingers down together take turns: their samples interleave by time,
        // each move steering while it lasts (d, then o→n, then →t for "don't").
        if let start = all.first?.times.first, all.count > 1,
           all.allSatisfy({ ($0.times.first ?? 0) - start <= KeyButton.pairWindow }) {
            let samples = all.flatMap { zip($0.path, $0.times).map { (point: $0, time: $1) } }.sorted { $0.time < $1.time }
            path = samples.map(\.point); times = samples.map(\.time)
        }
        let turns = !path.isEmpty
        for (i, segment) in all.enumerated() where !turns {
            let cutoff = i + 1 < all.count ? (all[i + 1].times.first ?? .infinity) : .infinity
            for (point, time) in zip(segment.path, segment.times) where time < cutoff {
                path.append(point)
                times.append(time)
            }
        }
        // A finger that landed after every stroke ended carries the word on to its
        // key (T→h, then a finger on i): it steers rather than forcing a letter.
        let end = all.compactMap { $0.times.last }.max() ?? 0
        // Fingers that took turns are already one path; fingers one after another
        // keep a stroke each, for the decoder to split the word between.
        var perFinger = turns || all.count < 2 ? [] : all.map { SwipeStroke(points: $0.path, times: $0.times) }
        var closingTaps: [SwipeStroke] = []
        var forced: [CGPoint] = [], forcedTimes: [TimeInterval] = []
        for tap in taps where !strokes.isEmpty {
            // Landing within a lift's overlap of the last stroke's end still counts as after it.
            if tap.time >= end - 0.15 {
                while let t = times.last, t >= tap.time { path.removeLast(); times.removeLast() }
                path.append(tap.point); times.append(tap.time)
                // The decoder takes it as the word's last letter (see SwipeDecoder.scoredStrokes).
                closingTaps.append(SwipeStroke(points: [tap.point], times: [tap.time]))
            } else { forced.append(tap.point); forcedTimes.append(tap.time) }
        }
        if !closingTaps.isEmpty, !turns {
            if perFinger.isEmpty { perFinger = all.map { SwipeStroke(points: $0.path, times: $0.times) } }
            perFinger += closingTaps
        }
        lastSwipeFingers = (all.count + taps.count, turns, forcedTimes)
        // Every touch as it was, for the Nintype-style engine: strokes, then taps, nothing cut or merged.
        // Each with its lift, taps included, so the engine sees how long each finger rested.
        let touches = all.map(\.touch) + (strokes.isEmpty ? [] : tapSegments.map(\.touch))   // a lone short touch is already `all`
        return (all[0].button, path, times, forced, perFinger, touches)
    }

    func clearSwipeTrail() {
        swipeSegments = []
        swipeTrail.clear()
        hideMagnifier()
    }

    /// Touches landing in the gaps between keys (or the side margins of a
    /// centered row) hit-test to this view and would be silently dropped —
    /// a major cause of missed presses during fast typing. Route them to the
    /// nearest key instead, so the whole keyboard surface is tappable like
    /// the system keyboard.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        if view === self || (view as? KeyButton).map({ letter(of: $0) != nil }) == true,
           let target = likelyLetterButton(at: point) {
            return target
        }
        guard view === self, bounds.contains(point) else { return favoringPageKey(view, at: point) }
        return favoringPageKey(nearestButton(to: point) ?? view, at: point)
    }

    /// The page key (123 / ABC) is the one aimed for in a hurry; it takes the
    /// gap and the near third of the language switch beside it.
    // ponytail: fixed third, a tunable if it steals real switch taps.
    private func favoringPageKey(_ view: UIView?, at point: CGPoint) -> UIView? {
        guard let button = view as? KeyButton, button.key.action == .modeChange,
              let row = buttonRows.first(where: { $0.contains { $0 === button } }),
              let index = row.firstIndex(where: { $0 === button }), index > 0,
              [.symbols, .alphabet, .numberShift].contains(row[index - 1].key.action),
              point.x < button.frame.minX + button.frame.width / 3 else { return view }
        return row[index - 1]
    }

    /// How often each letter continues the word being typed, asked as a tap
    /// lands; nil or empty when the letters should keep their drawn shapes.
    var nextLetterCounts: (() -> [Unicode.Scalar: Int]?)?

    /// Where this user's taps land on each letter key: the keys are read as
    /// sitting there (KeyTargeting, and the centres correction weighs taps by).
    var touchModel = TouchModel()

    /// The letter key a tap on or between letters means once the word so far
    /// is weighed in (see `KeyTargeting`); nil without odds to weigh.
    private func likelyLetterButton(at point: CGPoint) -> KeyButton? {
        let counts = nextLetterCounts?() ?? [:]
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
        // No odds and nothing learned of these keys: they keep their drawn shapes.
        guard !counts.isEmpty || buttons.keys.contains(where: { touchModel.offsets[String($0)] != nil }) else { return nil }
        let pitch = SwipeDecoder.pitch(of: buttons.values.map(\.center))
        let frames = Dictionary(uniqueKeysWithValues: buttons.map { letter, button in
            let shift = touchModel.shift(of: letter, pitch: pitch)
            return (letter, button.frame.offsetBy(dx: shift.dx, dy: shift.dy))
        })
        return KeyTargeting.letter(at: point, keys: frames, counts: counts.isEmpty ? [:] : keyCounts, pitch: pitch)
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
    ///
    /// `aim` moves each letter key that share of the way to where the user's
    /// taps land on it (`touchModel`). Swipes use half: on SwipeBenchmark it
    /// gained 3 - 8 points top-1 when swipes land like taps and cost nothing
    /// when they land on the drawn centres (full strength cost up to 3).
    func characterKeyCentres(aim: CGFloat = 0) -> [CGPoint] {
        let buttons = buttonRows.flatMap { $0 }.filter { SwipeLexicon.isCharacterKey($0.key) }
        guard aim > 0, !touchModel.offsets.isEmpty else { return buttons.map(\.center) }
        let pitch = SwipeDecoder.pitch(of: buttons.map(\.center))
        return buttons.map { button in
            guard let letter = letter(of: button) else { return button.center }
            let shift = touchModel.shift(of: letter, pitch: pitch)
            return CGPoint(x: button.center.x + aim * shift.dx, y: button.center.y + aim * shift.dy)
        }
    }

    func hasLetter(above button: KeyButton) -> Bool {
        letterKeyCentres(drawn: true).values.contains { $0.y < button.frame.minY }
    }

    /// The space bar's frame, in this view's coordinates.
    func spaceKeyFrame() -> CGRect? {
        buttonRows.joined().first { $0.key.action == .space }?.frame
    }

    /// The centre of each single-letter key, by its lowercase letter: where
    /// the user aims at it (`touchModel`), or as drawn.
    func letterKeyCentres(drawn: Bool = false) -> [Unicode.Scalar: CGPoint] {
        var centres: [Unicode.Scalar: CGPoint] = [:]
        for button in buttonRows.joined() {
            if let letter = letter(of: button) { centres[letter] = button.center }
        }
        guard !drawn, !touchModel.offsets.isEmpty else { return centres }
        let pitch = SwipeDecoder.pitch(of: Array(centres.values))
        return Dictionary(uniqueKeysWithValues: centres.map { letter, centre in
            let shift = touchModel.shift(of: letter, pitch: pitch)
            return (letter, CGPoint(x: centre.x + shift.dx, y: centre.y + shift.dy))
        })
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
}
