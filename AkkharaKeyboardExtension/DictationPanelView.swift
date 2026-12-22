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
    var onLanguage: ((String) -> Void)?
    /// Review or manual editing confirmed, with corrected text, phrase ends, and phrases with a word fixed.
    var onInsert: ((String, [Int], Set<Int>) -> Void)?

    private(set) var isReviewing = false
    private var text = ""
    /// Where each dictated phrase ends in `text`, kept in step with the fixes.
    private var phraseEnds: [Int] = []
    private var fixedPhrases: Set<Int> = []
    private var doubts: [AkkharaCorrector.DoubtfulWord] = []
    /// Every word of the text, the doubts among them: any can be tapped to fix.
    private var tappable: [NSRange] = []
    /// The word whose alternatives the top row shows.
    private var picked: NSRange?
    private struct ReviewSnapshot {
        var text: String
        var doubts: [AkkharaCorrector.DoubtfulWord]
        var phraseEnds: [Int]
        var fixedPhrases: Set<Int>
    }
    private var reviewHistory: [ReviewSnapshot] = []
    /// The text's words (the controller has the segmenter).
    var segment: ((String) -> [NSRange])?
    /// Alternatives for a word nothing doubted, in the text it's in.
    var suggest: ((NSRange, String) -> [String])?
    /// ✎ tapped: type over `selection` of the text with the keys.
    var onEdit: ((String, NSRange) -> Void)?

    private static let red = UIColor(red: 0.95, green: 0.24, blue: 0.19, alpha: 1)
    private let theme: KeyboardTheme
    private let top = UIStackView()
    /// Shown when more than one language's model is on the phone; a tap lists them.
    private let language = UIButton(type: .system)
    private let recording = UIImageView(image: UIImage(systemName: "waveform"))
    private let hint = UILabel()
    private let chips = UIStackView()
    /// The suggestion chips scroll sideways when they don't fit.
    private let chipScroll = UIScrollView()
    private let cancel = UIButton(type: .system)
    private let finish = UIButton(type: .system)
    private let undoCorrection = UIButton(type: .system)
    private let wave: SoundWaveView
    private let status = UILabel()
    private let words = UITextView()
    private var wordsHeight: NSLayoutConstraint!
    private let squiggles = CAShapeLayer()
    /// A clear button over each underlined word.
    private var wordButtons: [UIButton] = []

    init(theme: KeyboardTheme) {
        self.theme = theme
        wave = SoundWaveView(color: theme.subTextOnPlate)
        super.init(frame: .zero)
        backgroundColor = theme.plate

        let logo = UIImageView(image: UIImage(named: "akkhara-logo"))
        logo.contentMode = .scaleAspectFit
        recording.tintColor = Self.red
        recording.contentMode = .scaleAspectFit
        hint.textColor = theme.subTextOnPlate
        hint.isHidden = true
        language.isHidden = SharedStore.dictationLanguages.count < 2
        language.accessibilityIdentifier = "dictationLanguage"
        language.showsMenuAsPrimaryAction = true
        showLanguage(SharedStore.dictationLanguage)
        top.addArrangedSubview(logo)
        top.addArrangedSubview(language)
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
        plain.baseForegroundColor = theme.textOnPlate
        plain.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium))
        cancel.configuration = plain
        cancel.accessibilityLabel = SharedStore.localized("Cancel")
        cancel.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        undoCorrection.setTitle(SharedStore.localized("Undo"), for: .normal)
        undoCorrection.setTitleColor(theme.textOnPlate, for: .normal)
        undoCorrection.accessibilityLabel = SharedStore.localized("Undo dictation correction")
        undoCorrection.accessibilityIdentifier = "undoDictationCorrection"
        undoCorrection.isHidden = true
        undoCorrection.addAction(UIAction { [weak self] _ in self?.undoLastCorrection() }, for: .touchUpInside)
        setFinish(processing: false)
        finish.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.isReviewing { self.onInsert?(self.text, self.phraseEnds, self.fixedPhrases) } else { self.onFinish?() }
        }, for: .touchUpInside)

        status.textColor = theme.subTextOnPlate
        status.text = SharedStore.localized("Listening…")
        status.font = Self.font(status.text ?? "", 15)
        // VoiceOver (and the UI test) reads the status through the moving bars.
        status.isAccessibilityElement = false
        wave.isAccessibilityElement = true
        wave.accessibilityIdentifier = "dictationLevel"
        words.isEditable = false
        words.isSelectable = false
        words.backgroundColor = .clear
        words.hideEdgeBlur()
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
        for view in [top, chipScroll, cancel, finish, undoCorrection, middle] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        wordsHeight = words.heightAnchor.constraint(equalToConstant: 0)
        wordsHeight.priority = .init(999)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            top.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            top.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            top.heightAnchor.constraint(equalToConstant: 46),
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
            undoCorrection.centerXAnchor.constraint(equalTo: centerXAnchor),
            undoCorrection.centerYAnchor.constraint(equalTo: cancel.centerYAnchor),
            undoCorrection.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            undoCorrection.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
            undoCorrection.leadingAnchor.constraint(greaterThanOrEqualTo: cancel.trailingAnchor, constant: 8),
            undoCorrection.trailingAnchor.constraint(lessThanOrEqualTo: finish.leadingAnchor, constant: -8),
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

    /// The pill with the current language, and its menu of the downloaded ones.
    private func showLanguage(_ current: String) {
        var pill = UIButton.Configuration.filled()
        pill.cornerStyle = .capsule
        pill.baseBackgroundColor = theme.keyBackground
        pill.baseForegroundColor = theme.textOnPlate
        pill.attributedTitle = AttributedString(Self.languageName(current),
                                                attributes: AttributeContainer([.font: Self.font(Self.languageName(current), 15, .semibold)]))
        pill.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        pill.imagePlacement = .trailing
        pill.imagePadding = 6
        language.configuration = pill
        language.menu = UIMenu(children: SharedStore.dictationLanguages.map { code in
            UIAction(title: Self.languageName(code), state: code == current ? .on : .off) { [weak self] _ in
                guard code != current else { return }
                self?.showLanguage(code)
                self?.onLanguage?(code)
            }
        })
    }

    private static func languageName(_ code: String) -> String { code == "km" ? "ខ្មែរ" : code == "fr" ? "Français" : "English" }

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
        language.isHidden = true
        self.text = text
        self.phraseEnds = phraseEnds
        fixedPhrases = []
        self.doubts = doubts
        reviewHistory = []
        undoCorrection.isHidden = true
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
        config.baseBackgroundColor = theme.textOnPlate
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
        finish.isEnabled = !processing
    }

    private func render() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 6
        let styled = NSMutableAttributedString(string: text, attributes: [
            .font: KeyboardFont.current.font(for: text, size: 24), .foregroundColor: theme.textOnPlate, .paragraphStyle: paragraph,
        ])
        if let picked { styled.addAttribute(.backgroundColor, value: Self.red.withAlphaComponent(0.25), range: picked) }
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
        let words = segment?(text) ?? []
        tappable = (doubts.map(\.range) + words.filter { word in !doubts.contains { NSIntersectionRange($0.range, word).length > 0 } })
            .sorted { $0.location < $1.location }
        wordButtons.forEach { $0.removeFromSuperview() }
        wordButtons = tappable.map { range in
            // On the panel, not in the text view, which hides its subviews from VoiceOver.
            let button = UIButton(type: .custom)
            button.accessibilityLabel = (text as NSString).substring(with: range)
            let doubted = doubts.contains { $0.range == range }
            button.accessibilityHint = doubted ? SharedStore.localized("Tap an underlined word to fix it") : nil
            button.accessibilityIdentifier = doubted ? "doubtfulWord" : "dictatedWord"
            button.addAction(UIAction { [weak self] _ in self?.pick(range) }, for: .touchUpInside)
            addSubview(button)
            return button
        }
    }

    private func drawSquiggles() {
        for (range, button) in zip(tappable, wordButtons) {
            // Only the part in view takes taps, so a word scrolled away can't cover the buttons above.
            let frame = words.convert(rects(for: range).reduce(CGRect.null) { $0.union($1) }, to: self).insetBy(dx: -2, dy: -6)
            button.frame = frame.intersection(words.convert(words.bounds, to: self))
            button.isHidden = !isReviewing || button.frame.isNull
        }
        let path = UIBezierPath()
        for doubt in doubts {
            for rect in rects(for: doubt.range) {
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
        }
        squiggles.path = isReviewing ? path.cgPath : nil
    }

    private func pick(_ range: NSRange) {
        picked = range
        showTopRow()
        render()
    }

    /// The logo and hint, or the picked word's suggestion bar.
    private func showTopRow() {
        undoCorrection.isHidden = reviewHistory.isEmpty || !isReviewing
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        hint.text = doubts.isEmpty ? nil : SharedStore.localized("Tap an underlined word to fix it")
        hint.font = Self.font(hint.text ?? "", 13)
        guard let picked else {
            top.isHidden = false
            chipScroll.isHidden = true
            return
        }
        let heard = (text as NSString).substring(with: picked)
        let alternatives = doubts.first { $0.range == picked }?.alternatives
            ?? (suggest?(picked, text) ?? []).filter { $0 != heard }
        chips.addArrangedSubview(chip("“\(heard)”", color: theme.subTextOnPlate, filled: false) { [weak self] in self?.choose(nil) })
        for (i, word) in alternatives.enumerated() {
            chips.addArrangedSubview(chip(word, color: theme.textOnPlate, filled: i == 0) { [weak self] in self?.choose(word) })
        }
        let edit = chip("", color: theme.textOnPlate, filled: true) { [weak self] in
            guard let self else { return }
            self.picked = nil
            self.showTopRow()
            self.render()
            self.onEdit?(self.text, picked)
        }
        edit.setImage(UIImage(systemName: "pencil", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)), for: .normal)
        edit.tintColor = theme.textOnPlate
        edit.accessibilityLabel = SharedStore.localized("Edit")
        edit.accessibilityIdentifier = "editDictatedWord"
        chips.addArrangedSubview(edit)
        top.isHidden = true
        chipScroll.isHidden = false
        chipScroll.contentOffset = .zero
    }

    private func chip(_ title: String, color: UIColor, filled: Bool, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.setTitleColor(color, for: .normal)
        button.titleLabel?.font = Self.font(title, 18, filled ? .semibold : .regular)
        button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 14, bottom: 0, right: 14)
        button.backgroundColor = filled ? theme.keyBackground : .clear
        button.layer.cornerRadius = 10
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    /// The picked word becomes `word`, or stays as heard (nil); either way it's no longer in doubt.
    private func choose(_ word: String?) {
        guard let picked else { return }
        if let word, word != (text as NSString).substring(with: picked) {
            reviewHistory.append(ReviewSnapshot(text: text, doubts: doubts, phraseEnds: phraseEnds, fixedPhrases: fixedPhrases))
        }
        doubts.removeAll { $0.range == picked }
        if let word { replace(picked, with: word) }
        self.picked = nil
        makeWordButtons()
        showTopRow()
        render()
    }

    private func undoLastCorrection() {
        guard let previous = reviewHistory.popLast() else { return }
        text = previous.text; doubts = previous.doubts
        phraseEnds = previous.phraseEnds; fixedPhrases = previous.fixedPhrases
        picked = nil
        makeWordButtons(); showTopRow(); render()
        UIAccessibility.post(notification: .announcement, argument: SharedStore.localized("Correction undone"))
    }

    /// `range` of the text becomes `word`: doubts it touches are settled, those after it and the
    /// phrase ends move with it, and its phrase counts as fixed.
    private func replace(_ range: NSRange, with word: String) {
        let end = NSMaxRange(range)
        if let phrase = phraseEnds.firstIndex(where: { $0 >= end }) { fixedPhrases.insert(phrase) }
        text = (text as NSString).replacingCharacters(in: range, with: word)
        let shift = (word as NSString).length - range.length
        doubts.removeAll { NSIntersectionRange($0.range, range).length > 0 }
        for i in doubts.indices where doubts[i].range.location >= end { doubts[i].range.location += shift }
        phraseEnds = phraseEnds.map { $0 >= end ? $0 + shift : $0 > range.location ? range.location + (word as NSString).length : $0 }
    }

    /// Confirm typing and insert, replacing the span between unchanged ends first
    /// (edits in two places settle the words between them too).
    func finishEdit(_ edited: String) {
        let old = Array(text.utf16), new = Array(edited.utf16)
        var head = 0
        while head < min(old.count, new.count), old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < min(old.count, new.count) - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        if head + tail < max(old.count, new.count) {
            let range = NSRange(location: head, length: old.count - head - tail)
            replace(range, with: (edited as NSString).substring(with: NSRange(location: head, length: new.count - head - tail)))
        }
        onInsert?(text, phraseEnds, fixedPhrases)
    }
}

/// While a dictated word is being fixed, the dictated text in place of the app's field: the
/// keyboard's keys, suggestions and corrections work on it as they would on the app's text.
final class DictationTextProxy: NSObject, UITextDocumentProxy {
    private(set) var text: NSString
    /// In UTF-16 units, as `adjustTextPosition` counts.
    private(set) var selection: NSRange
    var onChange: (() -> Void)?

    init(text: String, selection: NSRange) {
        self.text = text as NSString
        self.selection = selection
    }

    var documentContextBeforeInput: String? { text.substring(to: selection.location) }
    var documentContextAfterInput: String? { text.substring(from: NSMaxRange(selection)) }
    var selectedText: String? { selection.length > 0 ? text.substring(with: selection) : nil }
    var documentInputMode: UITextInputMode? { nil }
    let documentIdentifier = UUID()
    var hasText: Bool { text.length > 0 }

    func insertText(_ string: String) {
        text = text.replacingCharacters(in: selection, with: string) as NSString
        selection = NSRange(location: selection.location + (string as NSString).length, length: 0)
        onChange?()
    }

    /// The selection, or one mark before the cursor (as iOS does with Khmer).
    func deleteBackward() {
        if selection.length == 0 {
            guard let last = text.substring(to: selection.location).unicodeScalars.last else { return }
            selection = NSRange(location: selection.location - last.utf16.count, length: last.utf16.count)
        }
        insertText("")
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        select(NSRange(location: (offset < 0 ? selection.location : NSMaxRange(selection)) + offset, length: 0))
    }

    /// Clamped to the text.
    func select(_ range: NSRange) {
        let location = min(max(0, range.location), text.length)
        selection = NSRange(location: location, length: min(max(0, range.length), text.length - location))
        onChange?()
    }

    func setMarkedText(_ markedText: String, selectedRange: NSRange) { insertText(markedText) }
    func unmarkText() {}
}

/// Above the keys while a dictated word is fixed: the text with its cursor or selection, and ✓
/// to go back to the review. Tapping the text moves the cursor there.
final class DictationEditView: UIView {
    private static let maximumHeight: CGFloat = 112
    var onDone: (() -> Void)?
    var onTap: ((Int) -> Void)?
    private(set) var heightConstraint: NSLayoutConstraint!
    // TextKit 2: TextKit 1 draws the left half of ោ ៅ ើ… as a missing glyph in Google Sans.
    // Never touch `layoutManager`, which silently switches the view back.
    private let words = UITextView()
    private let caret = CALayer()
    private let theme: KeyboardTheme

    init(theme: KeyboardTheme) {
        self.theme = theme
        super.init(frame: .zero)
        heightConstraint = heightAnchor.constraint(equalToConstant: 44)
        heightConstraint.isActive = true
        backgroundColor = theme.plate
        words.isEditable = false
        words.isSelectable = false
        words.backgroundColor = .clear
        words.hideEdgeBlur()
        // This field is inside the keyboard; its viewport is already above the keys.
        words.contentInsetAdjustmentBehavior = .never
        words.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        words.textContainer.lineFragmentPadding = 0
        words.showsVerticalScrollIndicator = false
        words.accessibilityIdentifier = "dictationEditText"
        words.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        caret.backgroundColor = tintColor.cgColor
        words.layer.addSublayer(caret)
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = theme.textOnPlate
        config.baseForegroundColor = theme.isDark ? .black : .white
        config.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        let done = UIButton(configuration: config)
        done.accessibilityLabel = SharedStore.localized("Done")
        done.accessibilityIdentifier = "dictationEditDone"
        done.addAction(UIAction { [weak self] _ in self?.onDone?() }, for: .touchUpInside)
        let separator = UIView()
        separator.backgroundColor = theme.textOnPlate.withAlphaComponent(0.15)
        separator.isUserInteractionEnabled = false
        for view in [words, done, separator] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            words.topAnchor.constraint(equalTo: topAnchor),
            words.bottomAnchor.constraint(equalTo: bottomAnchor),
            words.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            words.trailingAnchor.constraint(equalTo: done.leadingAnchor, constant: -12),
            // Keep Validate beside the first line, independent of the editor's height.
            done.topAnchor.constraint(equalTo: topAnchor),
            done.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            done.widthAnchor.constraint(equalToConstant: 52),
            done.heightAnchor.constraint(equalToConstant: 40),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private var selection = NSRange(location: 0, length: 0)

    /// Fit the phrase beside Validate, with scrolling once three or so lines fill the row.
    func preferredHeight(for width: CGFloat) -> CGFloat {
        // Text margins (16 + 12), Validate (52), and its trailing margin (12).
        let textWidth = max(1, width - 92)
        let fit = words.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height
        return min(Self.maximumHeight, max(44, ceil(fit)))
    }

    func show(_ proxy: DictationTextProxy) {
        let text = proxy.text as String
        selection = proxy.selection
        let styled = NSMutableAttributedString(string: text, attributes: [
            .font: KeyboardFont.current.font(for: text, size: 20), .foregroundColor: theme.textOnPlate,
        ])
        if selection.length > 0 { styled.addAttribute(.backgroundColor, value: tintColor.withAlphaComponent(0.3), range: selection) }
        words.attributedText = styled
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        words.layoutIfNeeded()
        // Resolve wrapped lines at the field's current width before locating the selection.
        // Including words beyond the viewport, which scrolling to them needs.
        if let layout = words.textLayoutManager { layout.ensureLayout(for: layout.documentRange) }
        guard let position = words.position(from: words.beginningOfDocument, offset: NSMaxRange(selection)) else { return }
        let rect = words.caretRect(for: position)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caret.frame = CGRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height)
        caret.isHidden = selection.length > 0
        CATransaction.commit()
        // At a line boundary the trailing caret can be on the next line. Keep the
        // selected word itself visible while replacing it, then follow the cursor.
        if selection.length > 0,
           let start = words.position(from: words.beginningOfDocument, offset: selection.location),
           let range = words.textRange(from: start, to: position) {
            let selected = words.selectionRects(for: range)
                .map(\.rect).filter { $0.width > 0 }
                .reduce(CGRect.null) { $0.union($1) }
            if !selected.isNull {
                words.scrollRectToVisible(selected.insetBy(dx: 0, dy: -8), animated: false)
                return
            }
        }
        words.scrollRectToVisible(rect.insetBy(dx: 0, dy: -8), animated: false)
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let position = words.closestPosition(to: tap.location(in: words)) else { return }
        onTap?(words.offset(from: words.beginningOfDocument, to: position))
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
