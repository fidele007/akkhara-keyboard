//
//  KeyButton.swift
//  AkkharaKeyboardExtension
//
//  A single interactive key. Handles press highlighting, a preview popup for
//  character keys, long-press insertion of the sub-label, and auto-repeat for
//  repeatable keys (backspace).
//
//  Keys without a long-press variant commit on touch-DOWN like the system
//  keyboard: firing on touch-up added a full finger-contact of latency and
//  silently dropped the key whenever the touch was cancelled (page reloads,
//  system gestures) — the main cause of missed presses during fast typing.
//

import UIKit

protocol KeyButtonDelegate: AnyObject {
    func keyButton(_ button: KeyButton, didTap key: Key)
    func keyButton(_ button: KeyButton, didLongPress key: Key)
    /// A completed swipe, as points in the KEYBOARD's coordinate space.
    func keyButton(_ button: KeyButton, didSwipe path: [CGPoint])
    /// Undo `text`, which this key already inserted on touch-down or as a
    /// long-press sub-label, because the gesture turned out to be a swipe.
    func keyButton(_ button: KeyButton, didRetract text: String)
    /// Read once per touch rather than per move; the setting lives in the App
    /// Group and must not be hit on every touch event.
    var isSwipeEnabled: Bool { get }
}

final class KeyButton: UIView {

    let key: Key
    private let theme: KeyboardTheme
    weak var delegate: KeyButtonDelegate?

    private let mainLabel = UILabel()
    private let subLabel = UILabel()
    private let iconView = UIImageView()

    private var longPressTimer: Timer?
    private var repeatDelayTimer: Timer?
    private var repeatTimer: Timer?
    private var didFireLongPress = false
    private var didCommitOnDown = false
    private var touchStart: CGPoint = .zero
    private var swipePath: [CGPoint] = []
    private var isSwiping = false

    /// True while a touch is in progress on this key. KeyboardView keeps
    /// tracking buttons alive across page switches so the touch isn't cancelled.
    private(set) var isTracking = false

    init(key: Key, theme: KeyboardTheme) {
        self.key = key
        self.theme = theme
        super.init(frame: .zero)
        setupView()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Setup

    private func setupView() {
        layer.cornerRadius = 5
        layer.masksToBounds = false
        backgroundColor = key.isSpecial ? theme.specialKeyBackground : theme.keyBackground

        // Subtle drop shadow to mimic the raised key look.
        layer.shadowColor = theme.keyShadow.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        layer.shadowOpacity = 1.0

        if let icon = key.icon {
            iconView.image = UIImage(systemName: icon)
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
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath

        if key.icon != nil {
            let side = min(bounds.width, bounds.height) * 0.5
            iconView.frame = CGRect(x: (bounds.width - side) / 2,
                                    y: (bounds.height - side) / 2,
                                    width: side, height: side)
        } else {
            let baseSize = min(bounds.height * 0.42, 24) * key.fontScale
            mainLabel.font = KeyboardFont.current.font(for: key.label, size: max(11, baseSize))
            if key.subLabel != nil {
                // Main label sits slightly lower; sub-label pinned top-right.
                mainLabel.frame = CGRect(x: 0, y: bounds.height * 0.18,
                                         width: bounds.width, height: bounds.height * 0.72)
                subLabel.frame = CGRect(x: bounds.width * 0.45, y: 2,
                                        width: bounds.width * 0.5, height: bounds.height * 0.3)
            } else {
                mainLabel.frame = bounds
            }
        }
    }

    // MARK: - Touch handling

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        didFireLongPress = false
        didCommitOnDown = false
        isSwiping = false
        swipePath = []
        isTracking = true
        touchStart = touches.first?.location(in: self) ?? .zero
        setHighlighted(true)

        if key.isRepeatable {
            // Fire once immediately, then begin repeating after a short delay.
            delegate?.keyButton(self, didTap: key)
            repeatDelayTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.delegate?.keyButton(self, didTap: self.key)
                }
            }
        } else {
            showPreview()
            if key.subLabel != nil {
                // Long-press keys must wait for touch-up to know which of the
                // two characters the user meant.
                longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                    self?.fireSubLabel()
                }
            } else if key.action != .nextKeyboard {
                // Commit on touch-down. The globe key stays on touch-up so the
                // app isn't opened out from under an active touch.
                didCommitOnDown = true
                delegate?.keyButton(self, didTap: key)
            }
        }
    }

    /// Routes a drag to one of three outcomes: continue an in-progress swipe,
    /// fire the sub-label flick, or promote to a swipe.
    ///
    /// A vertical flick inserts the sub-label immediately — the fast way to
    /// reach a SHIFT-page character without pressing SHIFT or holding the key.
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let container = superview else { return }

        if isSwiping {
            swipePath.append(touch.location(in: container))
            return
        }
        guard !key.isRepeatable else { return }

        let point = touch.location(in: self)
        if !didFireLongPress, key.subLabel != nil,
           Key.isFlick(dx: point.x - touchStart.x, dy: point.y - touchStart.y,
                       keyHeight: bounds.height) {
            fireSubLabel()
            return
        }
        guard delegate?.isSwipeEnabled == true,
              Key.shouldPromoteToSwipe(point: point, start: touchStart,
                                       bounds: bounds, hasSubLabel: key.subLabel != nil)
        else { return }
        beginSwipe(at: touch, in: container)
    }

    /// What this key has already put in the document during this touch, if
    /// anything — so a swipe can take it back out again.
    private var pendingInsertion: String? {
        if didFireLongPress { return key.subLabel }
        if didCommitOnDown, case .character(let text) = key.action { return text }
        return nil
    }

    /// Take over the touch as a word gesture.
    private func beginSwipe(at touch: UITouch, in container: UIView) {
        isSwiping = true
        cancelTimers()
        hidePreview()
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
        }
        swipePath = [convert(touchStart, to: container), touch.location(in: container)]
    }

    /// Commit the sub-label (long-press timer or flick) and stop this touch
    /// from also delivering the main character on touch-up.
    private func fireSubLabel() {
        didFireLongPress = true
        cancelTimers()
        hidePreview()
        delegate?.keyButton(self, didLongPress: key)
        setHighlighted(false)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isSwiping {
            let path = swipePath
            finishTouch(deliverTap: false)
            delegate?.keyButton(self, didSwipe: path)
            return
        }
        finishTouch(deliverTap: !didFireLongPress && !didCommitOnDown && !key.isRepeatable)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouch(deliverTap: false)
    }

    private func finishTouch(deliverTap: Bool) {
        isTracking = false
        cancelTimers()
        hidePreview()
        setHighlighted(false)
        if deliverTap {
            delegate?.keyButton(self, didTap: key)
        }
        didFireLongPress = false
        didCommitOnDown = false
        isSwiping = false
        swipePath = []
        // If a page switch retired this button mid-touch, remove it now.
        (superview as? KeyboardView)?.keyButtonDidFinishTouch(self)
    }

    private func cancelTimers() {
        longPressTimer?.invalidate(); longPressTimer = nil
        repeatDelayTimer?.invalidate(); repeatDelayTimer = nil
        repeatTimer?.invalidate(); repeatTimer = nil
    }

    private func setHighlighted(_ highlighted: Bool) {
        let normal = key.isSpecial ? theme.specialKeyBackground : theme.keyBackground
        backgroundColor = highlighted ? normal.highlighted : normal
    }

    // MARK: - Preview popup

    private var previewLabel: UILabel?

    private func showPreview() {
        // Only character keys with a text label get a preview bubble.
        guard key.icon == nil, !key.isSpecial, !key.label.isEmpty, previewLabel == nil,
              let container = superview else { return }

        let preview = UILabel()
        preview.text = key.label
        preview.textAlignment = .center
        preview.textColor = theme.keyText
        preview.backgroundColor = theme.popupBackground
        preview.font = KeyboardFont.current.font(for: key.label, size: 30)
        preview.layer.cornerRadius = 6
        preview.layer.masksToBounds = true

        let width = max(bounds.width, 42)
        let height = bounds.height + 14
        var originX = frame.midX - width / 2
        originX = min(max(originX, 2), container.bounds.width - width - 2)
        preview.frame = CGRect(x: originX, y: frame.minY - height - 4, width: width, height: height)
        container.addSubview(preview)
        previewLabel = preview
    }

    private func hidePreview() {
        previewLabel?.removeFromSuperview()
        previewLabel = nil
    }
}

private extension UIColor {
    /// A slightly shifted variant used for the pressed state.
    var highlighted: UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        // Darken light keys, lighten dark keys.
        let delta: CGFloat = (r + g + b) / 3 > 0.5 ? -0.12 : 0.15
        return UIColor(red: max(0, min(1, r + delta)),
                       green: max(0, min(1, g + delta)),
                       blue: max(0, min(1, b + delta)),
                       alpha: a)
    }
}
