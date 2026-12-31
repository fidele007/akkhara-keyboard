//
//  KeyButton.swift
//  AkkharaKeyboardExtension
//
//  A single interactive key. Handles press highlighting, a preview popup for
//  character keys, long-press insertion of the sub-label, and auto-repeat for
//  repeatable keys (backspace), and cursor movement by holding or dragging
//  the space bar.
//
//  Keys without a long-press variant commit on touch-DOWN like the system
//  keyboard: firing on touch-up added a full finger-contact of latency and
//  silently dropped the key whenever the touch was cancelled (page reloads,
//  system gestures) — the main cause of missed presses during fast typing.
//  Space is the exception: it types on touch-up, because until then the touch
//  may still turn into a cursor drag.
//

import UIKit

protocol KeyButtonDelegate: AnyObject {
    func keyButton(_ button: KeyButton, didTap key: Key)
    /// A completed swipe, as points in the KEYBOARD's coordinate space.
    /// `times` are when each point was touched (seconds), for where the finger paused.
    /// `strokes` is each finger's own stroke when several fingers swiped one
    /// word one after another (empty otherwise): decoding them separately keeps
    /// what `path`, the strokes cut where the next finger landed, throws away.
    /// `touches` is every finger's stroke and every tap, untouched, for the Nintype-style engine.
    func keyButton(_ button: KeyButton, didSwipe path: [CGPoint], times: [TimeInterval], taps: [CGPoint], strokes: [SwipeStroke], touches: [SwipeStroke])
    /// Undo `text`, which this key already inserted on touch-down or as a
    /// long-press sub-label, because the gesture turned out to be a swipe.
    func keyButton(_ button: KeyButton, didRetract text: String)
    /// A character typed by a flick or a long-press, or chosen from the
    /// hold-to-reveal popup.
    func keyButton(_ button: KeyButton, didSelect text: String)
    /// Space-bar cursor control: begins on a hold or a sideways drag, then
    /// reports whole-character steps (negative is left) until the touch ends.
    func keyButtonDidBeginCursorMove(_ button: KeyButton)
    func keyButton(_ button: KeyButton, didMoveCursorBy steps: Int)
    func keyButtonDidEndCursorMove(_ button: KeyButton)
    /// Backspace drag: dragging left deletes character by character, dragging back
    /// restores. Reports how many characters the finger is past (zero or more).
    func keyButtonDidBeginDragDelete(_ button: KeyButton)
    func keyButton(_ button: KeyButton, didDragDeleteCharacters count: Int)
    func keyButtonDidEndDragDelete(_ button: KeyButton)
    /// Read once per touch rather than per move; the setting lives in the App
    /// Group and must not be hit on every touch event.
    var isSwipeEnabled: Bool { get }
    /// A swipe just ended and its word is still open to more strokes and taps
    /// (as in Nintype, where a touch landing soon after joins the word). A key
    /// pressed now types nothing until it lifts: it may turn out to be part of
    /// that word rather than a new letter.
    var swipeMergeOpen: Bool { get }
    /// "Nintype touches": letters type on lift, and a touch that is not Nintype's simple tap is a stroke.
    var nintypeTouches: Bool { get }
    /// The hide key was held (it splits or joins the tablet keyboard).
    func keyButtonDidHold(_ button: KeyButton)
}

final class KeyButton: UIView {

    let key: Key
    private let theme: KeyboardTheme
    weak var delegate: KeyButtonDelegate?

    private let mainLabel = UILabel()
    private let subLabel = UILabel()
    /// The character a vertical drag is about to type, sliding in over the
    /// main label; see `showFlick`.
    private let flickLabel = UILabel()
    private let iconView = UIImageView()
    /// Marks a key whose hold popup has more than its shift character.
    private let moreDot = UIView()
    /// SharedStore.holdDotsEnabled, read once per keyboard build.
    static var showsHoldDots = true
    /// The iPad's full-size keycaps: rounder, the hint centred above the
    /// letter, and function keys labelled in their outer bottom corner.
    static var tabletStyle = false
    /// Whether a consonant flicked up types its subscript.
    static var subscriptFlicks = true
    /// Taps back on each key press; nil when the user hasn't turned it on.
    static var haptic: UIImpactFeedbackGenerator?

    private var longPressTimer: Timer?
    private var repeatDelayTimer: Timer?
    private var repeatTimer: Timer?
    private var didFireLongPress = false
    private var didCommitOnDown = false
    /// Where the current touch began, in the key's coordinates.
    private(set) var touchStart: CGPoint = .zero
    private var swipePath: [CGPoint] = []
    private var swipeTimes: [TimeInterval] = []
    private var swipeVerticalPeak: CGFloat = 0
    private(set) var isSwiping = false
    /// Cached at touch-down; see `KeyButtonDelegate.isSwipeEnabled`.
    private var swipeEnabled = false
    /// A flick seen while swipe typing is on. It commits on touch-up rather
    /// than mid-drag, because until then it may still grow into a swipe.
    private var isFlickPending = false
    /// What the flick or long-press of this touch types (or typed).
    private var flickText: String?
    /// Direction of this touch's flick, or down for a long-press.
    private var flickDownward = true
    private var alternatesPopup: KeyAlternatesPopup?
    /// Space bar only: the touch is moving the cursor, and types no space.
    private var isMovingCursor = false
    /// Finger x at the last cursor step, in this key's coordinates.
    private var cursorAnchorX: CGFloat = 0
    /// Finger travel per cursor step, and the sideways drag that starts one.
    private static let cursorStepWidth: CGFloat = 9
    private static let cursorDragThreshold: CGFloat = 12
    /// Backspace only: the touch is deleting by dragging, and no longer repeats.
    private var isDragDeleting = false
    /// Finger travel per character of a backspace drag.
    private static let deleteStepWidth: CGFloat = 12

    /// True while a touch is in progress on this key. KeyboardView keeps
    /// tracking buttons alive across page switches so the touch isn't cancelled.
    private(set) var isTracking = false
    /// When this key's finger landed. Fingers landing within `pairWindow` of each
    /// other are one two-thumb gesture, not rollover typing.
    private(set) var touchBegan: TimeInterval = 0
    static let pairWindow: TimeInterval = 0.15
    /// Tracking with a finger actually still down. `isTracking` alone can outlive its
    /// finger (a touch the button never heard end), and one stale key would stop
    /// every later swipe: others read it as a second finger on the keys.
    var hasLiveTouch: Bool {
        guard isTracking, let phase = currentTouch?.phase else { return false }
        return phase != .ended && phase != .cancelled
    }

    init(key: Key, theme: KeyboardTheme) {
        self.key = key
        self.theme = theme
        super.init(frame: .zero)
        setupView()
        if key.action == .nextKeyboard {
            // Takes the globe's touches for UIInputViewController.handleInputModeList.
            let control = UIControl(frame: bounds)
            control.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            control.isAccessibilityElement = false
            addSubview(control)
            globeControl = control
        }
    }

    /// The globe key's touch surface; see `KeyboardView.configureGlobe`.
    private(set) var globeControl: UIControl?

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Setup

    private func setupView() {
        // VoiceOver reads each key, and UI tests find it, by what it types.
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        accessibilityLabel = Self.accessibilityName(of: key)
        // Continuous ("squircle") corners, sized in layoutSubviews.
        layer.cornerCurve = .continuous
        backgroundColor = restingBackground
        // Two thumbs on one key while typing fast: without this UIKit drops
        // the second touch, losing its letter. See `touchesBegan`.
        isMultipleTouchEnabled = true
        // No drop shadow: sampling the iOS 26 keyboard directly under a key
        // finds the plate colour unchanged. The raised-plate shadow of earlier
        // releases is gone, and adding one is the clearest tell that a keyboard
        // is not the system's.

        if let icon = key.icon {
            iconView.image = icon == Key.grinningFaceIcon ? Self.grinningFace : UIImage(systemName: icon)
            iconView.tintColor = theme.keyText
            iconView.contentMode = .scaleAspectFit
            addSubview(iconView)
        } else {
            mainLabel.text = key.label
            mainLabel.textAlignment = .center
            mainLabel.textColor = theme.keyText
            mainLabel.adjustsFontSizeToFitWidth = true
            mainLabel.minimumScaleFactor = 0.5
            addSubview(mainLabel)

            flickLabel.textAlignment = .center
            flickLabel.textColor = theme.keyText
            flickLabel.adjustsFontSizeToFitWidth = true
            flickLabel.minimumScaleFactor = 0.5
            flickLabel.alpha = 0
            addSubview(flickLabel)
            // The sliding labels would otherwise draw over neighbouring keys.
            clipsToBounds = true

            if let sub = key.subLabel {
                subLabel.text = sub
                subLabel.textAlignment = .center
                subLabel.textColor = theme.subLabelText
                subLabel.font = KeyboardFont.current.font(for: sub, size: 10)
                // Faces that place combining marks on a dotted circle (Google
                // Sans does) draw wider than the system font, so a two-mark
                // sub-label like េះ would otherwise truncate to an ellipsis.
                subLabel.adjustsFontSizeToFitWidth = true
                subLabel.minimumScaleFactor = 0.6
                addSubview(subLabel)
            }
            if key.holdsMoreCharacters {
                accessibilityHint = SharedStore.localized("Touch and hold for more characters.")
            }
            if key.holdsMoreCharacters, Self.showsHoldDots {
                moreDot.backgroundColor = theme.subLabelText
                moreDot.isUserInteractionEnabled = false
                addSubview(moreDot)
            }
        }
    }

    /// The system keyboard's emoji-key glyph: an outlined face with filled
    /// eyes and an open, filled grin. Template-rendered so it takes the tint.
    private static let grinningFace: UIImage = {
        let size: CGFloat = 24
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            UIColor.black.set()
            let face = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 22, height: 22))
            face.lineWidth = 1.8
            face.stroke()
            UIBezierPath(ovalIn: CGRect(x: 7.3, y: 6.5, width: 2.6, height: 4)).fill()
            UIBezierPath(ovalIn: CGRect(x: 14.1, y: 6.5, width: 2.6, height: 4)).fill()
            let mouth = UIBezierPath(arcCenter: CGPoint(x: 12, y: 13.2), radius: 6.2,
                                     startAngle: 0, endAngle: .pi, clockwise: true)
            mouth.close()
            mouth.fill()
        }.withRenderingMode(.alwaysTemplate)
    }()

    override func layoutSubviews() {
        super.layoutSubviews()
        // Measured off iOS 26: a 41.7pt-tall key carries a ~7pt radius. Kept as
        // a ratio so the shorter landscape key stays in proportion, capped so a
        // tall Khmer key doesn't drift toward a pill.
        // The iPad's taller keys keep the ratio (~12pt at 74pt).
        layer.cornerRadius = min(bounds.height * 0.168, Self.tabletStyle ? 13 : 10)
        // Function keys sit in the corner nearest the keyboard's edge, as on the iPad.
        let corner = Self.tabletStyle && key.isSpecial && key.action != .space
        let towardRight = (superview.map { frame.midX > $0.bounds.midX }) ?? false
        layer.borderWidth = theme.keyBorder != nil && !isPlain ? 1.5 : 0
        layer.borderColor = theme.keyBorder?.cgColor

        if key.icon != nil {
            let side = min(min(bounds.width, bounds.height) * (corner ? 0.36 : 0.5), 26)
            let inset = bounds.height * 0.16
            iconView.frame = corner
                ? CGRect(x: towardRight ? bounds.width - side - inset : inset,
                         y: bounds.height - side - inset, width: side, height: side)
                : CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2,
                         width: side, height: side)
        } else {
            // Khmer letters (scale 1) grow into the iPad's taller keys; Latin ones are already scaled up.
            let cap: CGFloat = Self.tabletStyle && key.fontScale == 1 && !key.isSpecial ? 28 : 24
            let baseSize = min(bounds.height * 0.42, cap) * key.fontScale
            mainLabel.font = KeyboardFont.current.font(for: key.label, size: max(11, baseSize))
            if corner {
                let inset = bounds.height * 0.14
                mainLabel.textAlignment = towardRight ? .right : .left
                mainLabel.frame = CGRect(x: inset, y: bounds.height * 0.45,
                                         width: bounds.width - 2 * inset, height: bounds.height * 0.55 - inset * 0.6)
            } else if key.subLabel != nil, Self.tabletStyle {
                // The iPad's hint: centred, small and grey above the letter.
                mainLabel.frame = CGRect(x: 0, y: bounds.height * 0.3,
                                         width: bounds.width, height: bounds.height * 0.62)
                subLabel.frame = CGRect(x: 0, y: bounds.height * 0.08,
                                        width: bounds.width, height: bounds.height * 0.3)
                subLabel.font = KeyboardFont.current.font(for: key.subLabel!, size: 13)
            } else if key.subLabel != nil {
                // Main label sits slightly lower; sub-label pinned top-right.
                mainLabel.frame = CGRect(x: 0, y: bounds.height * 0.18,
                                         width: bounds.width, height: bounds.height * 0.72)
                subLabel.frame = CGRect(x: bounds.width * 0.45, y: 2,
                                        width: bounds.width * 0.5, height: bounds.height * 0.3)
            } else {
                mainLabel.frame = bounds
            }
            flickLabel.bounds = mainLabel.bounds
            flickLabel.center = mainLabel.center
            // Bottom-right, clear of the sub-label above and of marks below the base.
            let side: CGFloat = 4
            moreDot.frame = CGRect(x: bounds.width - side - 4, y: bounds.height - side - 4,
                                   width: side, height: side)
            moreDot.layer.cornerRadius = side / 2
        }
    }

    /// What VoiceOver calls `key`: its label, or for an icon key what it does.
    private static func accessibilityName(of key: Key) -> String {
        switch key.action {
        case .backspace: return SharedStore.localized("Delete")
        case .shift, .unshift: return SharedStore.localized("Shift")
        case .space: return SharedStore.localized("Space")
        case .enter: return SharedStore.localized("Return")
        case .emoji: return SharedStore.localized("Emoji")
        case .modeChange: return SharedStore.localized("Next Layout")
        case .nextKeyboard: return SharedStore.localized("Next keyboard")
        case .dismissKeyboard: return SharedStore.localized("Hide keyboard")
        case .toggleSplit: return SharedStore.localized("Split keyboard")
        default: return key.label.isEmpty ? (key.icon ?? "") : key.label
        }
    }

    // MARK: - Touch handling

    /// The touch this key is following; another landing on the key ends it.
    private var currentTouch: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { begin(touch) }
    }

    private func begin(_ touch: UITouch) {
        // A finger landing while another still holds the key (rollover onto
        // the same key): finish the first press as if lifted, then type again.
        if isTracking {
            abandonSwipe()
            endTouch()
        }
        currentTouch = touch
        // A finger landing during a real word gesture continues it (Nintype
        // style) instead of cutting it short as a thumb sliding off a tap.
        touchBegan = touch.timestamp
        trailView?.promoteWordLikeSwipes(besides: self)
        let joining = trailView?.hasJoinableSwipe(besides: self) == true
        // Before this key types anything, so the other key's tap lands first.
        if !joining {
            trailView?.abandonSwipes(besides: self)
            trailView?.clearSwipeTrail() // a new swipe wipes the fading one
        }
        abandonedSwipe = false
        didFireLongPress = false
        didCommitOnDown = false
        isSwiping = false
        isFlickPending = false
        isMovingCursor = false
        isDragDeleting = false
        flickText = nil
        flickDownward = true
        swipeEnabled = key.action != .space && delegate?.isSwipeEnabled == true
            && trailView?.hasForeignTouch(besides: self) != true
        nintypeTouch = swipeEnabled && isCharacterKey && delegate?.nintypeTouches == true
        swipePath = []
        swipeTimes = []
        swipeVerticalPeak = 0
        maxTravel = 0
        sawSecondFinger = false
        retracted = false
        isTracking = true
        touchStart = touch.location(in: self)
        swipePath = [touch.location(in: superview)]
        swipeTimes = [touch.timestamp]
        if joining {
            swipeEnabled = true
            isSwiping = true
            trailView?.extendSwipeTrail(with: swipePath, from: self)
            return
        }
        setHighlighted(true)
        Self.haptic?.impactOccurred()
        Self.haptic?.prepare()

        if key.isRepeatable {
            // Wait to distinguish a tap from a reversible drag.
            // Holding still starts normal backspace repeats.

            repeatDelayTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.didCommitOnDown = true
                self.delegate?.keyButton(self, didTap: self.key)
                self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.delegate?.keyButton(self, didTap: self.key)
                }
            }
        } else if key.action == .dismissKeyboard {
            // Hides on lift; holding splits or joins the keyboard instead.
            longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.didFireLongPress = true
                self.delegate?.keyButtonDidHold(self)
            }
        } else if key.action == .space {
            // Types on touch-up; holding still hands the touch to the cursor.
            longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                self?.beginCursorMove(atX: self?.touchStart.x ?? 0)
            }
        } else {
            showPreview()
            if hasFlick {
                // Long-press keys must wait for touch-up to know which of the
                // two characters the user meant.
                longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                    guard let self else { return }
                    guard self.key.subLabel != nil else { return }
                    if self.key.alternates.isEmpty {
                        self.fireSubLabel()
                    } else {
                        self.showAlternates()
                    }
                }
            } else if nintypeTouch {
                // Nintype types nothing until the finger lifts. Holding still types the letter and opens its accents.
                if !key.alternates.isEmpty {
                    longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                        guard let self, !self.isSwiping else { return }
                        self.didCommitOnDown = true
                        self.delegate?.keyButton(self, didTap: self.key)
                        self.showAlternates()
                    }
                }
            } else if key.action != .emoji, !(swipeEnabled && delegate?.swipeMergeOpen == true) {
                // Commit on touch-down. The emoji key stays on touch-up so the
                // panel isn't laid over the keys under an active touch.
                didCommitOnDown = true
                delegate?.keyButton(self, didTap: key)
                if !key.alternates.isEmpty {
                    // Accented letters: the letter is already typed, so
                    // holding opens the popup and a pick replaces it.
                    longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                        self?.showAlternates()
                    }
                }
            }
        }
    }

    /// Routes a drag to one of three outcomes: continue an in-progress swipe,
    /// fire the sub-label flick, or promote to a swipe.
    ///
    /// A vertical flick inserts the sub-label — the fast way to reach a
    /// SHIFT-page character without pressing SHIFT or holding the key. With
    /// swipe typing on, the flick waits for touch-up: a word swiped upward
    /// starts exactly like a flick, and firing early hijacked it.
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = currentTouch, touches.contains(touch), let container = superview, !abandonedSwipe
        else { return }

        if isSwiping {
            swipePath.append(touch.location(in: container))
            swipeTimes.append(touch.timestamp)
            // Coalesced touches fill in the samples between frames, so a fast
            // stroke draws as a curve rather than a polyline.
            let samples = event?.coalescedTouches(for: touch) ?? [touch]
            trailView?.extendSwipeTrail(with: samples.map { $0.location(in: container) }, from: self)
            return
        }
        if let popup = alternatesPopup {
            popup.updateSelection(at: touch.location(in: popup))
            return
        }
        if key.action == .backspace {
            let travel = touchStart.x - touch.location(in: self).x
            if !isDragDeleting, travel >= Self.deleteStepWidth {
                isDragDeleting = true
                cancelTimers()
                delegate?.keyButtonDidBeginDragDelete(self)
            }
            if isDragDeleting {
                delegate?.keyButton(self, didDragDeleteCharacters: max(0, Int(travel / Self.deleteStepWidth)))
            }
            return
        }
        guard !key.isRepeatable else { return }

        let point = touch.location(in: self)
        maxTravel = max(maxTravel, hypot(point.x - touchStart.x, point.y - touchStart.y))
        if key.action == .space {
            if !isMovingCursor, abs(point.x - touchStart.x) >= Self.cursorDragThreshold {
                beginCursorMove(atX: point.x)
            }
            if isMovingCursor { moveCursor(toX: point.x) }
            return
        }
        // Two fingers on the keys means fast typing, not a word gesture: the
        // lifting finger's slide is not a swipe. Latched for the rest of the
        // touch, so it can't turn into one once the other finger lifts.
        if swipeEnabled, trailView?.hasForeignTouch(besides: self) == true {
            swipeEnabled = false
            sawSecondFinger = true
        }
        if swipeEnabled {
            // Keep the initial leg too: promotion may happen only after a turn.
            for sample in event?.coalescedTouches(for: touch) ?? [touch] {
                swipePath.append(sample.location(in: container))
                swipeTimes.append(sample.timestamp)
                let dy = sample.location(in: self).y - touchStart.y
                if abs(dy) > abs(swipeVerticalPeak) { swipeVerticalPeak = dy }
            }
        }
        if swipeEnabled,
           Key.shouldPromoteToSwipe(point: point, start: touchStart,
                                    bounds: bounds, hasSubLabel: hasFlick,
                                    verticalPeak: swipeVerticalPeak,
                                    letterAbove: trailView?.hasLetter(above: self) == true) {
            beginSwipe(at: touch, in: container)
            return
        }
        guard !didFireLongPress, !isFlickPending else { return }
        let dx = point.x - touchStart.x, dy = point.y - touchStart.y
        let upcoming = abs(dy) > abs(dx) ? key.flickText(downward: dy > 0, subscripts: Self.subscriptFlicks) : nil
        showFlick(upcoming, downward: dy > 0,
                  progress: abs(dy) / Key.flickDistance(keyHeight: bounds.height))
        guard Key.isFlick(dx: dx, dy: dy, keyHeight: bounds.height), let text = upcoming
        else { return }
        flickText = text
        flickDownward = dy > 0
        if swipeEnabled {
            isFlickPending = true
            cancelTimers()
        } else {
            fireSubLabel()
        }
    }

    /// What this key has already put in the document during this touch, if
    /// anything — so a swipe can take it back out again.
    private var pendingInsertion: String? {
        if didFireLongPress { return flickText ?? key.subLabel }
        if didCommitOnDown, case .character(let text) = key.action { return text }
        return nil
    }

    /// Show the hold-to-reveal popup, pre-selecting the sub-label (or, on a
    /// letter, the letter itself) so releasing without moving types exactly
    /// what holding the key always did.
    private func showAlternates() {
        guard alternatesPopup == nil, let container = superview else { return }
        let items = KeyAlternates.items(for: key)
        guard !items.isEmpty else { return }

        hidePreview()
        let popup = KeyAlternatesPopup(items: items, theme: theme)
        let width = KeyAlternatesPopup.preferredWidth(itemCount: items.count,
                                                      keyWidth: bounds.width,
                                                      maxWidth: container.bounds.width - 4)
        let height = bounds.height + 8
        let placement = KeyAlternates.layout(keyMidX: frame.midX,
                                             itemWidth: width / CGFloat(items.count),
                                             width: width,
                                             containerWidth: container.bounds.width)
        popup.isReversed = placement.reversed
        popup.frame = CGRect(x: placement.originX, y: popupOriginY(height: height, gap: 4, in: container),
                             width: width, height: height)
        container.addSubview(popup)
        popup.layoutIfNeeded()
        // Item 0 sits under the key, so releasing without moving types the
        // sub-label — exactly what holding the key did before popups existed.
        popup.updateSelection(at: popup.convert(CGPoint(x: frame.midX, y: frame.midY), from: container))
        alternatesPopup = popup
    }

    /// Y for a popup of `height` lifted `gap` above this key, pushed down just
    /// enough to stay inside the input view — the system clips anything above
    /// it, which chopped the top off popups on the top row.
    private func popupOriginY(height: CGFloat, gap: CGFloat, in container: UIView) -> CGFloat {
        let inputTop = container.superview.map { container.convert(CGPoint.zero, from: $0).y } ?? 0
        return max(frame.minY - height - gap, inputTop + 2)
    }

    private func hideAlternates() {
        alternatesPopup?.removeFromSuperview()
        alternatesPopup = nil
    }

    /// A word gesture under way that a second finger may carry on: it has
    /// travelled a few keys, so it is a word rather than a thumb's lift-off slide.
    var isJoinableSwipe: Bool {
        guard isSwiping else { return false }
        let length = zip(swipePath, swipePath.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        return length >= bounds.width
    }

    /// Nintype decides tap or stroke when the finger lifts (a tap ends close to
    /// where it began), not mid-touch at a set distance. A touch that ended
    /// this far from its start is a stroke however short: its letters ("look",
    /// which never gets two keys from the "l") go to the decoder, and a stroke
    /// that decodes to nothing types the key it began on.
    static let strokeReleaseFactor: CGFloat = 0.8

    /// A touch shorter than this is a fast tap whose finger slid on lift-off,
    /// however far it slid; only a deliberate stroke lasts longer.
    static let minStrokeDuration: TimeInterval = 0.12

    private var heldLongEnoughForStroke: Bool {
        guard let first = swipeTimes.first, let last = swipeTimes.last else { return false }
        return last - first >= Self.minStrokeDuration
    }

    private var isCharacterKey: Bool { if case .character = key.action { return true } else { return false } }

    private func promoteAtRelease() {
        guard !isSwiping, swipeEnabled, isTracking, !abandonedSwipe, key.action != .space, isCharacterKey,
              alternatesPopup == nil, !didFireLongPress, !isFlickPending, flickText == nil, !isMovingCursor, !isDragDeleting,
              let first = swipePath.first, let last = swipePath.last, let touch = currentTouch, let container = superview
        else { return }
        if nintypeTouch {
            // The lift itself is the stroke's last sample, so a pause before it counts.
            let stroke = SwipeStroke(points: swipePath + [last], times: swipeTimes + [touch.timestamp])
            guard let board = trailView, !NintypeDecoder.isSimpleTap(stroke, keyCentres: board.characterKeyCentres(),
                                                                     density: NintypeDecoder.pointDensity,
                                                                     uiScale: NintypeDecoder.pointUIScale) else { return }
        } else {
            guard hypot(last.x - first.x, last.y - first.y) >= bounds.width * Self.strokeReleaseFactor,
                  heldLongEnoughForStroke else { return }
        }
        beginSwipe(at: touch, in: container)
    }

    /// This touch follows Nintype's touch model (see `KeyButtonDelegate.nintypeTouches`).
    private var nintypeTouch = false

    /// A second finger is landing and this one has already wandered off its key
    /// for over a key width (a word's first letters, such as the "look" of
    /// looking, stay within two keys of the start, short of the swipe threshold):
    /// it is a word gesture the new finger carries on, not a tap that slid.
    func promoteIfWordLike() {
        guard !isSwiping, swipeEnabled, isTracking, !abandonedSwipe, key.action != .space,
              let touch = currentTouch, let container = superview,
              !bounds.contains(touch.location(in: self)),
              SwipePath.length(of: swipePath) >= bounds.width * Self.joinTravelFactor,
              heldLongEnoughForStroke else { return }
        beginSwipe(at: touch, in: container)
    }

    static let joinTravelFactor: CGFloat = 1.2

    /// Another finger landed mid-swipe: two-thumb typing, where this thumb
    /// slid as it lifted. Type the key it started on, as a tap, and ignore the
    /// rest of the touch.
    func abandonSwipe() {
        guard isSwiping else { return }
        isSwiping = false
        swipeEnabled = false
        sawSecondFinger = true
        abandonedSwipe = true
        swipePath = []
        swipeTimes = []
        trailView?.clearSwipeTrail()
        delegate?.keyButton(self, didTap: key)
    }

    /// Another key went down while this space bar is held: rollover typing.
    /// Space types on touch-up, so without this the next letter would land
    /// first (hello w → hellow ). Type the space now; the rest of the touch
    /// types nothing and moves no cursor.
    func commitHeldSpace() {
        guard key.action == .space, isTracking, !isMovingCursor else { return }
        endTouch()
    }

    /// Take over the touch as a word gesture.
    private func beginSwipe(at touch: UITouch, in container: UIView) {
        isSwiping = true
        isFlickPending = false
        cancelTimers()
        hidePreview()
        resetFlick()
        setHighlighted(false)
        if let inserted = pendingInsertion {
            // Two ways a character can already be in the document by now:
            // keys without a sub-label insert on touch-DOWN (see this file's
            // header — a deliberate latency fix), and a finger that dwelled
            // past the long-press delay before moving has inserted the
            // sub-label. Retract either rather than reverting the latency fix
            // or losing the gesture; only a promoted drag pays for it, never
            // an ordinary tap.
            didCommitOnDown = false
            didFireLongPress = false
            delegate?.keyButton(self, didRetract: inserted)
            retracted = true
        }
        trailView?.extendSwipeTrail(with: swipePath, from: self)
    }

    private var trailView: KeyboardView? { superview as? KeyboardView }

    private func beginCursorMove(atX x: CGFloat) {
        guard !isMovingCursor else { return }
        isMovingCursor = true
        cursorAnchorX = x
        cancelTimers()
        delegate?.keyButtonDidBeginCursorMove(self)
    }

    /// Step the cursor once per `cursorStepWidth` of travel, keeping the
    /// remainder so a slow drag doesn't lose distance.
    private func moveCursor(toX x: CGFloat) {
        let steps = Int((x - cursorAnchorX) / Self.cursorStepWidth)
        guard steps != 0 else { return }
        cursorAnchorX += CGFloat(steps) * Self.cursorStepWidth
        delegate?.keyButton(self, didMoveCursorBy: steps)
    }

    /// Commit the sub-label (long-press timer or flick) and stop this touch
    /// from also delivering the main character on touch-up. The bubble swaps
    /// to the sub-label so the user sees which character went in.
    private func fireSubLabel() {
        guard let text = flickText ?? key.subLabel else { return }
        flickText = text
        didFireLongPress = true
        cancelTimers()
        showFlick(text, downward: flickDownward, progress: 1)
        delegate?.keyButton(self, didSelect: text)
        setHighlighted(false)
    }

    /// Whether this key has a flick at all: a sub-label, or a subscript.
    private var hasFlick: Bool {
        key.subLabel != nil || key.flickText(downward: false, subscripts: Self.subscriptFlicks) != nil
    }

    /// Slide `text` in from the edge the finger pulls away from while the
    /// main label slides out, `progress` of the way (1 = the flick commits),
    /// the way an iPadOS key previews its flick. The bubble, which the finger
    /// doesn't cover, swaps halfway.
    private func showFlick(_ text: String?, downward: Bool, progress: CGFloat) {
        guard key.icon == nil, let font = mainLabel.font else { return }
        let p = text == nil ? 0 : min(max(progress, 0), 1)
        let shift = bounds.height * 0.5 * (downward ? 1 : -1)
        flickLabel.text = text
        if let text { flickLabel.font = KeyboardFont.current.font(for: text, size: font.pointSize) }
        flickLabel.transform = CGAffineTransform(translationX: 0, y: (p - 1) * shift)
        flickLabel.alpha = p
        mainLabel.transform = CGAffineTransform(translationX: 0, y: p * shift)
        mainLabel.alpha = 1 - p
        // Pulling down brings the sub-label itself down from its corner.
        subLabel.alpha = downward && text == key.subLabel ? 1 - p : 1
        if let preview = previewLabel {
            let shown = p >= 0.5 ? text ?? key.label : key.label
            preview.text = shown
            preview.font = KeyboardFont.current.font(for: shown, size: 30)
        }
    }

    private func resetFlick() {
        UIView.animate(withDuration: 0.15) {
            self.showFlick(nil, downward: self.flickDownward, progress: 0)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = currentTouch, touches.contains(touch) else { return }
        endTouch()
    }

    private func endTouch() {
        if let popup = alternatesPopup {
            // A touch that wandered off the popup commits nothing: better to
            // type no character than the wrong one.
            let choice = popup.selectedItem
            // A letter popup opens over the letter typed on touch-down: keep
            // it if chosen again, otherwise take it back out first.
            let typed = didCommitOnDown ? pendingInsertion : nil
            finishTouch(deliverTap: false)
            guard choice != typed else { return }
            if let typed { delegate?.keyButton(self, didRetract: typed) }
            if let choice { delegate?.keyButton(self, didSelect: choice) }
            return
        }
        promoteAtRelease()
        if isSwiping {
            trailView?.hideMagnifier()
            let segment = KeyboardView.SwipeSegment(button: self, path: swipePath, times: swipeTimes,
                                                    lifted: ProcessInfo.processInfo.systemUptime)
            let others = trailView?.hasSwipe(besides: self) == true
            finishTouch(deliverTap: false)
            // Another finger still swiping: the word isn't over until it lifts too.
            if others { trailView?.stashSwipe(segment); return }
            var (first, path, times, taps, strokes, touches) = trailView?.mergedSwipe(ending: segment)
                ?? (self, segment.path, segment.times, [], [], [segment.touch])
            // The lift itself, so a pause before it counts.
            if let last = path.last { path.append(last); times.append(segment.lifted) }
            first.delegate?.keyButton(first, didSwipe: path, times: times, taps: taps, strokes: strokes, touches: touches)
            return
        }
        if isMovingCursor {
            finishTouch(deliverTap: false)
            return
        }
        if isFlickPending { fireSubLabel() }
        finishTouch(deliverTap: !didFireLongPress && !didCommitOnDown && !isDragDeleting && !abandonedSwipe)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = currentTouch, touches.contains(touch) else { return }
        if isSwiping { trailView?.clearSwipeTrail() }
        finishTouch(deliverTap: false)
    }

    private var maxTravel: CGFloat = 0
    private var sawSecondFinger = false
    /// This touch's swipe was cut short by another finger; see `abandonSwipe`.
    private var abandonedSwipe = false
    private var retracted = false

    /// Records any touch that travelled half a key or ended as more than a
    /// tap, for diagnosing mis-swipes (see `SharedStore.gestureLog`).
    private func logGesture() {
        guard SharedStore.swipeEnabled, key.action != .space else { return }
        let outcome = abandonedSwipe ? "swipe→tap" : isSwiping ? "swipe" : isMovingCursor ? "cursor" : flickText != nil ? "flick"
            : didFireLongPress ? "hold" : "tap"
        let keys = maxTravel / max(min(bounds.width, bounds.height), 1)
        guard outcome != "tap" || keys >= 0.5 else { return }
        SharedStore.logGesture(String(format: "%@ key=%@ travel=%.2fkw %@%@%@",
            Self.logDateFormatter.string(from: Date()), String(describing: key.action), keys, outcome,
            retracted ? " retracted" : "", sawSecondFinger ? " 2fingers" : ""))
    }

    /// Milliseconds, to tell overlapping thumbs from alternating ones.
    private static let logDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter
    }()

    private func finishTouch(deliverTap: Bool) {
        logGesture()
        isTracking = false
        currentTouch = nil
        cancelTimers()
        hidePreview()
        resetFlick()
        setHighlighted(false)
        if deliverTap {
            delegate?.keyButton(self, didTap: key)
        }
        didFireLongPress = false
        didCommitOnDown = false
        isSwiping = false
        isFlickPending = false
        swipePath = []
        swipeTimes = []
        hideAlternates()
        if isMovingCursor {
            isMovingCursor = false
            delegate?.keyButtonDidEndCursorMove(self)
        }
        if isDragDeleting {
            isDragDeleting = false
            delegate?.keyButtonDidEndDragDelete(self)
        }
        // If a page switch retired this button mid-touch, remove it now.
        (superview as? KeyboardView)?.keyButtonDidFinishTouch(self)
    }

    private func cancelTimers() {
        longPressTimer?.invalidate(); longPressTimer = nil
        repeatDelayTimer?.invalidate(); repeatDelayTimer = nil
        repeatTimer?.invalidate(); repeatTimer = nil
    }

    /// Drawn without a key plate, like the emoji panel's ABC and delete.
    var isPlain = false {
        didSet { backgroundColor = restingBackground }
    }

    private var restingBackground: UIColor {
        if isPlain { return .clear }
        return key.isSpecial ? theme.specialKeyBackground : theme.keyBackground
    }

    /// The system keyboard never tints a key that pops a preview bubble — the
    /// bubble *is* the feedback, and tinting underneath it double-reports the
    /// press. Function keys and space have no bubble, so they dim while held.
    private func setHighlighted(_ highlighted: Bool) {
        guard !showsPreview else { return }
        guard highlighted else {
            backgroundColor = restingBackground
            return
        }
        backgroundColor = key.isSpecial ? theme.specialKeyHighlight : theme.keyHighlight
    }

    // MARK: - Preview popup

    private var previewLabel: UILabel?

    /// Whether this key pops a preview bubble on touch-down. Gated on
    /// `.character` rather than `!isSpecial` so the space bar — which is an
    /// ordinary-coloured key carrying a wide "English"/"ខ្មែរ" label — doesn't
    /// pop a balloon the system keyboard never shows. `setHighlighted` reads
    /// the same property, so the bubble and the tint can't both appear.
    private var showsPreview: Bool {
        guard case .character = key.action else { return false }
        return key.icon == nil && !key.isSpecial && !key.label.isEmpty
    }

    private func showPreview() {
        guard showsPreview, previewLabel == nil, let container = superview else { return }

        let preview = UILabel()
        preview.text = key.label
        preview.textAlignment = .center
        preview.textColor = theme.keyText
        preview.backgroundColor = theme.popupBackground
        preview.font = KeyboardFont.current.font(for: key.label, size: 30)
        // A flick swaps in the sub-label, and a two-mark one like ោះ is wider
        // than the bubble at 30pt: shrink rather than truncate to an ellipsis.
        preview.adjustsFontSizeToFitWidth = true
        preview.minimumScaleFactor = 0.5
        preview.layer.cornerCurve = .continuous
        preview.layer.cornerRadius = 12
        preview.layer.masksToBounds = true
        // Wider than the key and lifted above it, the way the system bubble
        // overhangs the key it belongs to.
        let width = max(bounds.width * 1.3, 46)
        let height = bounds.height + 22
        var originX = frame.midX - width / 2
        originX = min(max(originX, 2), container.bounds.width - width - 2)
        preview.frame = CGRect(x: originX, y: popupOriginY(height: height, gap: 6, in: container),
                               width: width, height: height)
        container.addSubview(preview)
        previewLabel = preview
    }

    /// The preview bubble while a swipe passes over this key (see `KeyboardView.updateMagnifier`).
    func showSwipePreview() { showPreview() }
    func hideSwipePreview() { hidePreview() }

    private func hidePreview() {
        previewLabel?.removeFromSuperview()
        previewLabel = nil
    }

    /// The bubble and popup live in the keyboard view, not in this key, so a
    /// key removed mid-touch (a page switch under a swipe) would strand them.
    override func willMove(toSuperview newSuperview: UIView?) {
        if newSuperview == nil { hidePreview(); hideAlternates() }
    }
}
