//
//  DictationPanelView.swift
//  AkkharaKeyboardExtension
//
//  Takes the place of the suggestion bar while the app is listening, as in
//  Superwhisper: Cancel on the left, the words so far in the middle, and a red
//  pill on the right whose bars follow your voice. Tapping the pill finishes.
//  The keys stay where they are.
//

import UIKit

final class DictationPanelView: UIView {

    var onCancel: (() -> Void)?
    var onFinish: (() -> Void)?

    private static let red = UIColor(red: 0.95, green: 0.24, blue: 0.19, alpha: 1)
    private let wave = SoundWaveView(color: .white)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let words = UILabel()
    private let pill = RoundPill()

    init(theme: KeyboardTheme) {
        super.init(frame: .zero)
        backgroundColor = theme.plate

        let cancel = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.onCancel?() })
        cancel.setTitle(SharedStore.localized("Cancel"), for: .normal)
        cancel.setTitleColor(theme.subLabelText, for: .normal)
        cancel.titleLabel?.font = .systemFont(ofSize: 17)
        cancel.setContentHuggingPriority(.required, for: .horizontal)
        cancel.setContentCompressionResistancePriority(.required, for: .horizontal)

        words.font = .systemFont(ofSize: 15)
        words.textColor = theme.subLabelText
        words.textAlignment = .center
        words.lineBreakMode = .byTruncatingHead   // the newest words stay in view

        // Like Superwhisper: a solid red capsule with white bars, inside a faint ring.
        pill.layer.borderColor = Self.red.withAlphaComponent(0.45).cgColor
        pill.layer.borderWidth = 2
        pill.addAction(UIAction { [weak self] _ in self?.onFinish?() }, for: .touchUpInside)
        pill.isAccessibilityElement = true
        pill.accessibilityLabel = SharedStore.localized("Finish dictation")
        pill.accessibilityTraits = .button
        spinner.color = .white
        spinner.hidesWhenStopped = true
        for view in [wave, spinner] as [UIView] {
            view.isUserInteractionEnabled = false
            view.translatesAutoresizingMaskIntoConstraints = false
            pill.addSubview(view)
        }

        let row = UIStackView(arrangedSubviews: [cancel, words, pill])
        row.alignment = .center
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            pill.widthAnchor.constraint(equalToConstant: 84),
            pill.heightAnchor.constraint(equalTo: row.heightAnchor),
            wave.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
            wave.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            wave.widthAnchor.constraint(equalToConstant: 46),
            wave.heightAnchor.constraint(equalTo: pill.heightAnchor, multiplier: 0.62),
            spinner.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(state: DictationLink.State, partial: String) {
        words.text = partial
        let processing = state == .processing
        wave.isHidden = processing
        if processing { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    /// The app's voice level, 0...1.
    func setLevel(_ level: Double) { wave.setLevel(CGFloat(level)) }
}

/// Rounds itself once its own height is known: its parent's layoutSubviews runs
/// before the stack gives it a size, which left the corners square.
private final class RoundPill: UIControl {
    /// The solid capsule, a few points inside the ring that is the pill's own border.
    let fill = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        fill.backgroundColor = UIColor(red: 0.95, green: 0.24, blue: 0.19, alpha: 1)
        fill.isUserInteractionEnabled = false
        fill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fill)
        NSLayoutConstraint.activate([
            fill.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            fill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        fill.layer.cornerRadius = fill.bounds.height / 2
    }
}

/// Bars that rise and fall with the voice level, each a little differently, like a voice.
final class SoundWaveView: UIView {
    private let bars: [CALayer]
    private static let shape: [CGFloat] = [0.5, 0.8, 1, 0.7, 0.9, 0.6]
    private var level: CGFloat = 0

    init(color: UIColor) {
        bars = Self.shape.map { _ in CALayer() }
        super.init(frame: .zero)
        for bar in bars { bar.backgroundColor = color.cgColor; layer.addSublayer(bar) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width: CGFloat = 3.5
        let gap = (bounds.width - CGFloat(bars.count) * width) / CGFloat(bars.count - 1)
        for (i, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
            bar.position = CGPoint(x: CGFloat(i) * (width + gap) + width / 2, y: bounds.midY)
            bar.cornerRadius = width / 2
        }
        setLevel(level)
    }

    func setLevel(_ level: CGFloat) {
        self.level = level
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.08)
        for (i, bar) in bars.enumerated() {
            // Every bar answers on its own, so a steady voice still looks alive.
            let jitter = CGFloat.random(in: 0.35...1)
            // Never flat: a quiet room still shows short bars that stir.
            bar.transform = CATransform3DMakeScale(1, min(1, 0.18 + 0.04 * jitter + 0.8 * level * Self.shape[i] * jitter), 1)
        }
        CATransaction.commit()
    }
}
