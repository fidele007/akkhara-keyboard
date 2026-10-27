//
//  DictationPanelView.swift
//  AkkharaKeyboardExtension
//
//  Covers the keyboard while the app is listening: the logo and a red waveform
//  on top, ✕ and ✓ below them, then the bars that follow your voice and the
//  words so far. When the finished text has words that may be misheard, the
//  panel stays up to review them: each is underlined with a red squiggle, and
//  tapping one turns the top row into a suggestion bar (the word as heard, then
//  what it may have been). Insert puts the text in.
//

import UIKit

final class DictationPanelView: UIView {

    var onCancel: (() -> Void)?
    var onFinish: (() -> Void)?
    /// Insert tapped while reviewing, with the text as corrected, where its phrases end, and which had a word fixed.
    var onInsert: ((String, [Int], Set<Int>) -> Void)?

    private(set) var isReviewing = false
    private var text = ""
    /// Where each dictated phrase ends in `text`, kept in step with the fixes.
    private var phraseEnds: [Int] = []
    private var fixedPhrases: Set<Int> = []
    private var doubts: [AkkharaCorrector.DoubtfulWord] = []
    /// The doubt whose alternatives the top row shows.
    private var picked: Int?

    private static let red = UIColor(red: 0.95, green: 0.24, blue: 0.19, alpha: 1)
    private let theme: KeyboardTheme
    private let top = UIStackView()
    private let recording = UIImageView(image: UIImage(systemName: "waveform"))
    private let hint = UILabel()
    private let chips = UIStackView()
    /// The suggestion chips scroll sideways when they don't fit.
    private let chipScroll = UIScrollView()
    private let cancel = UIButton(type: .system)
    private let finish = UIButton(type: .system)
    private let wave: SoundWaveView
    private let status = UILabel()
    private let words = UITextView()
    private var wordsHeight: NSLayoutConstraint!
    private let squiggles = CAShapeLayer()
    /// A clear button over each underlined word.
    private var wordButtons: [UIButton] = []

    init(theme: KeyboardTheme) {
        self.theme = theme
        wave = SoundWaveView(color: theme.subLabelText)
        super.init(frame: .zero)
        backgroundColor = theme.plate

        let logo = UIImageView(image: UIImage(named: "akkhara-logo"))
        logo.contentMode = .scaleAspectFit
        recording.tintColor = Self.red
        recording.contentMode = .scaleAspectFit
        hint.textColor = theme.subLabelText
        hint.isHidden = true
        top.addArrangedSubview(logo)
        top.addArrangedSubview(UIView())
        top.addArrangedSubview(hint)
        top.addArrangedSubview(recording)
        top.alignment = .center
        top.spacing = 8
        chips.spacing = 6
        chips.translatesAutoresizingMaskIntoConstraints = false
        chipScroll.addSubview(chips)
        chipScroll.showsHorizontalScrollIndicator = false
        chipScroll.hideEdgeBlur()
        chipScroll.isHidden = true

        var plain = UIButton.Configuration.filled()
        plain.cornerStyle = .capsule
        plain.baseBackgroundColor = theme.keyBackground
        plain.baseForegroundColor = theme.keyText
        plain.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium))
        cancel.configuration = plain
        cancel.accessibilityLabel = SharedStore.localized("Cancel")
        cancel.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        setFinish(processing: false)
        finish.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.isReviewing { self.onInsert?(self.text, self.phraseEnds, self.fixedPhrases) } else { self.onFinish?() }
        }, for: .touchUpInside)

        status.textColor = theme.subLabelText
        status.text = SharedStore.localized("Listening…")
        status.font = Self.font(status.text ?? "", 15)
        // VoiceOver (and the UI test) reads the status through the moving bars.
        status.isAccessibilityElement = false
        wave.isAccessibilityElement = true
        wave.accessibilityIdentifier = "dictationLevel"
        words.isEditable = false
        words.isSelectable = false
        words.backgroundColor = .clear
        // Room below the last line for subscripts and the squiggles.
        words.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 10, right: 0)
        words.textContainer.lineFragmentPadding = 0
        words.showsVerticalScrollIndicator = false
        words.delegate = self
        words.accessibilityIdentifier = "dictatedWords"
        squiggles.strokeColor = Self.red.cgColor
        squiggles.fillColor = nil
        squiggles.lineWidth = 1.5
        words.layer.addSublayer(squiggles)

        let middle = UIStackView(arrangedSubviews: [wave, status, words])
        middle.axis = .vertical
        middle.alignment = .center
        middle.spacing = 6
        let area = UILayoutGuide()
        addLayoutGuide(area)
        for view in [top, chipScroll, cancel, finish, middle] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        wordsHeight = words.heightAnchor.constraint(equalToConstant: 0)
        wordsHeight.priority = .init(999)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            top.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            top.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            top.heightAnchor.constraint(equalToConstant: 36),
            logo.widthAnchor.constraint(equalToConstant: 30),
            logo.heightAnchor.constraint(equalToConstant: 30),
            recording.widthAnchor.constraint(equalToConstant: 26),
            chipScroll.topAnchor.constraint(equalTo: top.topAnchor),
            chipScroll.bottomAnchor.constraint(equalTo: top.bottomAnchor),
            chipScroll.leadingAnchor.constraint(equalTo: top.leadingAnchor),
            chipScroll.trailingAnchor.constraint(equalTo: top.trailingAnchor),
            chips.topAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.topAnchor),
            chips.bottomAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.bottomAnchor),
            chips.leadingAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.leadingAnchor),
            chips.trailingAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.trailingAnchor),
            chips.heightAnchor.constraint(equalTo: chipScroll.frameLayoutGuide.heightAnchor),
            cancel.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            cancel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            cancel.widthAnchor.constraint(equalToConstant: 64),
            cancel.heightAnchor.constraint(equalToConstant: 44),
            finish.topAnchor.constraint(equalTo: cancel.topAnchor),
            finish.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            finish.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
            finish.heightAnchor.constraint(equalToConstant: 44),
            area.topAnchor.constraint(equalTo: cancel.bottomAnchor),
            area.bottomAnchor.constraint(equalTo: bottomAnchor),
            middle.centerYAnchor.constraint(equalTo: area.centerYAnchor),
            middle.topAnchor.constraint(greaterThanOrEqualTo: area.topAnchor, constant: 8),
            middle.bottomAnchor.constraint(lessThanOrEqualTo: area.bottomAnchor, constant: -12),
            middle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            middle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            wave.widthAnchor.constraint(equalToConstant: 31),
            wave.heightAnchor.constraint(equalToConstant: 34),
            words.widthAnchor.constraint(equalTo: middle.widthAnchor),
            wordsHeight,
        ])
    }

    /// The selected Khmer font for text with Khmer, the system font otherwise.
    private static func font(_ text: String, _ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        KeyboardFont.current.font(for: text, size: size, weight: weight)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(state: DictationLink.State, partial: String) {
        guard !isReviewing else { return }
        let processing = state == .processing
        let loading = !processing && partial.isEmpty && DictationLink.loading
        status.text = SharedStore.localized(processing ? "Transcribing…" : loading ? "Loading the voice model…" : "Listening…")
        status.font = Self.font(status.text ?? "", 15)
        wave.accessibilityLabel = status.text
        setFinish(processing: processing)
        text = partial
        render()
    }

    /// The finished text, with the words to look at again.
    func review(_ text: String, doubts: [AkkharaCorrector.DoubtfulWord], phraseEnds: [Int] = []) {
        isReviewing = true
        self.text = text
        self.phraseEnds = phraseEnds
        fixedPhrases = []
        self.doubts = doubts
        picked = nil
        words.contentOffset = .zero
        makeWordButtons()
        wave.isHidden = true
        status.isHidden = true
        recording.isHidden = true
        hint.isHidden = false
        setFinish(processing: false)
        showTopRow()
        render()
    }

    /// The app's voice level, 0...1.
    func setLevel(_ level: Double) { wave.setLevel(CGFloat(level)) }

    /// ✓ while listening (spinning once finished), Insert while reviewing.
    private func setFinish(processing: Bool) {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = theme.keyText
        config.baseForegroundColor = theme.isDark ? .black : .white
        if isReviewing {
            let insert = SharedStore.localized("Insert")
            config.attributedTitle = AttributedString(insert, attributes: AttributeContainer([.font: Self.font(insert, 17, .semibold)]))
            finish.accessibilityLabel = SharedStore.localized("Insert")
        } else {
            config.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
            config.showsActivityIndicator = processing
            finish.accessibilityLabel = SharedStore.localized("Finish dictation")
        }
        finish.configuration = config
    }

    private func render() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 6
        let styled = NSMutableAttributedString(string: text, attributes: [
            .font: KeyboardFont.current.font(for: text, size: 24), .foregroundColor: theme.keyText, .paragraphStyle: paragraph,
        ])
        if let picked { styled.addAttribute(.backgroundColor, value: Self.red.withAlphaComponent(0.25), range: doubts[picked].range) }
        words.attributedText = styled
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // As tall as the text, until the space runs out and it scrolls.
        let fit = ceil(words.sizeThatFits(CGSize(width: words.bounds.width, height: .greatestFiniteMagnitude)).height)
        if wordsHeight.constant != fit {
            wordsHeight.constant = fit
            super.layoutSubviews()
        }
        if !isReviewing {
            // The newest words stay in view.
            words.contentOffset.y = max(0, words.contentSize.height - words.bounds.height)
        }
        // The stack places the text after this pass; settle it now or the buttons land where the text
        // was while listening (below the word, with the bars and status still above it).
        words.superview?.layoutIfNeeded()
        drawSquiggles()
    }

    /// Where `range` of the text is in the text view, a rect per line it spans.
    private func rects(for range: NSRange) -> [CGRect] {
        guard let start = words.position(from: words.beginningOfDocument, offset: range.location),
              let end = words.position(from: start, offset: range.length),
              let textRange = words.textRange(from: start, to: end) else { return [] }
        return words.selectionRects(for: textRange).map(\.rect).filter { $0.width > 0 }
    }

    /// One button per doubt, made when the doubts change: rebuilding them on every layout or scroll
    /// pulls the button out from under a finger mid-tap.
    private func makeWordButtons() {
        wordButtons.forEach { $0.removeFromSuperview() }
        wordButtons = doubts.enumerated().map { index, doubt in
            // On the panel, not in the text view, which hides its subviews from VoiceOver.
            let button = UIButton(type: .custom)
            button.accessibilityLabel = (text as NSString).substring(with: doubt.range)
            button.accessibilityHint = SharedStore.localized("Tap an underlined word to fix it")
            button.accessibilityIdentifier = "doubtfulWord"
            button.addAction(UIAction { [weak self] _ in self?.pick(index) }, for: .touchUpInside)
            addSubview(button)
            return button
        }
    }

    private func drawSquiggles() {
        let path = UIBezierPath()
        for (doubt, button) in zip(doubts, wordButtons) {
            let rects = rects(for: doubt.range)
            for rect in rects {
                // Each word its own squiggle, a little short of its ends so neighbours don't join up.
                let y = rect.maxY + 2, end = rect.maxX - 2
                var x = rect.minX + 2, up = true
                path.move(to: CGPoint(x: x, y: y))
                while x < end {
                    let next = min(x + 3, end)
                    path.addQuadCurve(to: CGPoint(x: next, y: y), controlPoint: CGPoint(x: (x + next) / 2, y: y + (up ? -2.5 : 2.5)))
                    x = next
                    up.toggle()
                }
            }
            // Only the part in view takes taps, so a word scrolled away can't cover the buttons above.
            let frame = words.convert(rects.reduce(CGRect.null) { $0.union($1) }, to: self).insetBy(dx: -4, dy: -6)
            button.frame = frame.intersection(words.convert(words.bounds, to: self))
            button.isHidden = !isReviewing || button.frame.isNull
        }
        squiggles.path = isReviewing ? path.cgPath : nil
    }

    private func pick(_ index: Int) {
        picked = index
        showTopRow()
        render()
    }

    /// The logo and hint, or the picked word's suggestion bar.
    private func showTopRow() {
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        hint.text = doubts.isEmpty ? nil : SharedStore.localized("Tap an underlined word to fix it")
        hint.font = Self.font(hint.text ?? "", 13)
        guard let picked else {
            top.isHidden = false
            chipScroll.isHidden = true
            return
        }
        let doubt = doubts[picked]
        let heard = (text as NSString).substring(with: doubt.range)
        chips.addArrangedSubview(chip("“\(heard)”", color: theme.subLabelText, filled: false) { [weak self] in self?.choose(nil) })
        for (i, word) in doubt.alternatives.enumerated() {
            chips.addArrangedSubview(chip(word, color: theme.keyText, filled: i == 0) { [weak self] in self?.choose(word) })
        }
        top.isHidden = true
        chipScroll.isHidden = false
        chipScroll.contentOffset = .zero
    }

    private func chip(_ title: String, color: UIColor, filled: Bool, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.setTitleColor(color, for: .normal)
        button.titleLabel?.font = Self.font(title, 18, filled ? .semibold : .regular)
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        button.backgroundColor = filled ? theme.keyBackground : .clear
        button.layer.cornerRadius = 10
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    /// The picked word becomes `word`, or stays as heard (nil); either way it's no longer in doubt.
    private func choose(_ word: String?) {
        guard let picked else { return }
        let doubt = doubts.remove(at: picked)
        defer { makeWordButtons() }
        if let word {
            if let phrase = phraseEnds.firstIndex(where: { $0 >= NSMaxRange(doubt.range) }) { fixedPhrases.insert(phrase) }
            text = (text as NSString).replacingCharacters(in: doubt.range, with: word)
            let shift = (word as NSString).length - doubt.range.length
            for i in doubts.indices where doubts[i].range.location > doubt.range.location { doubts[i].range.location += shift }
            phraseEnds = phraseEnds.map { $0 > doubt.range.location ? $0 + shift : $0 }
        }
        self.picked = nil
        showTopRow()
        render()
    }
}

extension DictationPanelView: UITextViewDelegate {
    // The word buttons follow the text as it scrolls.
    func scrollViewDidScroll(_ scrollView: UIScrollView) { if isReviewing { drawSquiggles() } }
}

/// Bars that rise and fall with the voice level, each a little differently, like a voice.
final class SoundWaveView: UIView {
    private let bars: [CALayer]
    private static let shape: [CGFloat] = [0.5, 0.8, 1, 0.7, 0.9, 0.6]
    private static let width: CGFloat = 3.5
    private var level: CGFloat = 0

    init(color: UIColor) {
        bars = Self.shape.map { _ in CALayer() }
        super.init(frame: .zero)
        for bar in bars { bar.backgroundColor = color.cgColor; layer.addSublayer(bar) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = Self.width
        // Close together, as in Superwhisper; centred in whatever width the view gets.
        let gap: CGFloat = 2
        let left = (bounds.width - CGFloat(bars.count) * width - CGFloat(bars.count - 1) * gap) / 2
        for (i, bar) in bars.enumerated() {
            bar.position = CGPoint(x: left + CGFloat(i) * (width + gap) + width / 2, y: bounds.midY)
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
            let scale = min(1, 0.18 + 0.04 * jitter + 0.8 * level * Self.shape[i] * jitter)
            // The height itself changes, not a scale, so the ends stay fully round instead of squashed.
            bar.bounds = CGRect(x: 0, y: 0, width: Self.width, height: max(Self.width, bounds.height * scale))
        }
        CATransaction.commit()
    }
}
