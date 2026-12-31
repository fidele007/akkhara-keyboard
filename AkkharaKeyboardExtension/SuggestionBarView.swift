//
//  SuggestionBarView.swift
//  AkkharaKeyboardExtension
//
//  The suggestion (smart) bar shown above the keys: a horizontally scrollable
//  row of candidate word buttons, ported from the Android smartbar.
//

import CoreText
import UIKit

protocol SuggestionBarViewDelegate: AnyObject {
    func suggestionBar(_ bar: SuggestionBarView, didSelect suggestion: String)
    /// A word's long-press menu: whether the keyboard learned it, and "Forget".
    func suggestionBar(_ bar: SuggestionBarView, isLearned word: String) -> Bool
    func suggestionBar(_ bar: SuggestionBarView, didRequestForget word: String)
    /// The quick-settings strip was closed after (possibly) changing settings;
    /// the controller should recompute the candidates.
    func suggestionBarDidChangeSettings(_ bar: SuggestionBarView)
    /// The clipboard chip was tapped.
    func suggestionBarDidPasteClipboard(_ bar: SuggestionBarView)
    /// The clipboard button in the quick-settings strip was tapped.
    func suggestionBarDidRequestClipboard(_ bar: SuggestionBarView)
    /// The palette button in the quick settings: pick the keyboard's colours.
    func suggestionBarDidRequestColors(_ bar: SuggestionBarView)
    /// The fixed microphone button in the suggestion bar was tapped.
    func suggestionBarDidRequestDictation(_ bar: SuggestionBarView)
    /// The settings button in the quick-settings strip was tapped.
    func suggestionBarDidRequestSettings(_ bar: SuggestionBarView)
    /// The logo was swiped down: hide the keyboard.
    func suggestionBarDidRequestDismiss(_ bar: SuggestionBarView)
    /// The plus after the candidates was tapped: the user wants to type
    /// the Khmer for the roman word being composed.
    func suggestionBarDidRequestTeach(_ bar: SuggestionBarView)
    /// The more-suggestions panel opened or closed over the keys.
    func suggestionBarDidToggleMore(_ bar: SuggestionBarView)
}

final class SuggestionBarView: UIView {

    static let preferredHeight: CGFloat = 44

    weak var delegate: SuggestionBarViewDelegate?

    private let theme: KeyboardTheme
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    /// The Akkhara logo at the leading edge (Android's smartbar logo button);
    /// toggles the quick-settings strip.
    private let logoButton = UIButton(type: .system)
    private var showingSettings = false
    /// Trailing chevron shown when the candidates run past the edge; opens
    /// the rest in a grid over the keys, like the iOS keyboard's.
    private let moreButton = UIButton(type: .system)
    private let actionButton = UIButton(type: .system)
    private var morePanel: UIView?
    /// Bar candidates cut off at the edge, hidden while the panel lists them.
    private var hiddenInBar: [UIView] = []
    private static let moreWidth: CGFloat = 44
    /// Pulled in to the chevron while it shows, so candidates never scroll
    /// under it (it has no fill to hide them on iOS 27).
    private lazy var scrollTrailing = scrollView.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor)
    private lazy var actionWidth = actionButton.widthAnchor.constraint(equalToConstant: 44)

    var isShowingMore: Bool { morePanel != nil }
    /// What the stack currently displays: the candidate list, or nil when it
    /// shows the settings strip. Lets `setSuggestions` skip rebuilding ~10
    /// subviews (plus an Auto Layout pass) when a keystroke produced the same
    /// candidates as the last one.
    private(set) var displayedSuggestions: [String]?
    /// The auto-correction the space key would apply; rendered tinted +
    /// underlined so the user knows what space will insert.
    private var displayedHighlight: String?
    /// The typed word, shown in quotes beside its auto-correction.
    private var displayedQuote: String?
    private var displayedTeach = false
    private static let teachWidth: CGFloat = 40

    init(theme: KeyboardTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setupView()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupView() {
        backgroundColor = theme.plate

        logoButton.setImage(UIImage(named: "akkhara-logo")?.withRenderingMode(.alwaysOriginal), for: .normal)
        logoButton.imageView?.contentMode = .scaleAspectFit
        logoButton.addTarget(self, action: #selector(logoTapped), for: .touchUpInside)
        logoButton.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: SharedStore.localized("Dismiss Keyboard")) { [weak self] _ in
                guard let self else { return false }
                self.delegate?.suggestionBarDidRequestDismiss(self)
                return true
            }
        ]
        let logoPan = UIPanGestureRecognizer(target: self, action: #selector(logoPanned(_:)))
        addGestureRecognizer(logoPan)
        logoButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(logoButton)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.hideEdgeBlur()
        addSubview(scrollView)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fill
        stack.spacing = 0
        scrollView.addSubview(stack)

        moreButton.tintColor = theme.textOnPlate
        moreButton.accessibilityLabel = SharedStore.localized("More Suggestions")
        moreButton.isHidden = true
        moreButton.addTarget(self, action: #selector(moreTapped), for: .touchUpInside)
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.setImage(UIImage(systemName: "chevron.down", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
        addSubview(moreButton)
        actionButton.tintColor = theme.textOnPlate
        actionButton.accessibilityIdentifier = "suggestionBarAction"
        actionButton.addTarget(self, action: #selector(actionTapped), for: .touchUpInside)
        actionButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionButton)
        updateActionButton()
        logoButton.accessibilityLabel = SharedStore.localized("Quick settings")
        let divider = makeSeparator()
        divider.translatesAutoresizingMaskIntoConstraints = false
        moreButton.addSubview(divider)

        NSLayoutConstraint.activate([
            logoButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            logoButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            logoButton.widthAnchor.constraint(equalToConstant: 34),
            logoButton.heightAnchor.constraint(equalToConstant: 34),

            scrollView.leadingAnchor.constraint(equalTo: logoButton.trailingAnchor, constant: 4),
            scrollTrailing,
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),

            moreButton.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor),
            actionButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionWidth,
            actionButton.topAnchor.constraint(equalTo: topAnchor),
            actionButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            moreButton.topAnchor.constraint(equalTo: topAnchor),
            moreButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: Self.moreWidth),
            divider.leadingAnchor.constraint(equalTo: moreButton.leadingAnchor),
            divider.topAnchor.constraint(equalTo: moreButton.topAnchor),
            divider.bottomAnchor.constraint(equalTo: moreButton.bottomAnchor)
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        sizeSlots()
        scrollView.layoutIfNeeded()   // size the stack before measuring it
        let overflows = displayedSuggestions != nil && (pasteOffer == nil || pasteInline)
            && stack.frame.width > scrollView.bounds.width + 1
        moreButton.isHidden = !overflows && morePanel == nil
        if overflows, morePanel == nil, let suggestions = displayedSuggestions {
            let (pairs, teachHidden) = hiddenFromBar(suggestions)
            moreButton.isEnabled = !pairs.isEmpty || teachHidden
        } else {
            moreButton.isEnabled = true
        }
        let inset: CGFloat = moreButton.isHidden ? 0 : -Self.moreWidth
        if scrollTrailing.constant != inset { scrollTrailing.constant = inset }
    }

    /// The widths of up to three spread candidates, with what each word needs.
    private var slots: [(width: NSLayoutConstraint, natural: CGFloat)] = []

    private func sizeSlots() {
        guard !slots.isEmpty else { return }
        var room = scrollView.bounds.width
        if pasteOffer != nil, !displayedTeach { room *= CGFloat(slots.count) / 3 }   // the chip keeps its third
        if displayedTeach { room -= Self.teachWidth }
        for (slot, width) in zip(slots, Self.slotWidths(slots.map(\.natural), in: room)) where slot.width.constant != width {
            slot.width.constant = width
        }
    }

    /// Equal slots, except that a word too long for one takes the room the others can spare.
    /// When they are too long together, each keeps its own width and the bar scrolls.
    static func slotWidths(_ natural: [CGFloat], in room: CGFloat) -> [CGFloat] {
        guard natural.reduce(0, +) <= room else { return natural }
        var share = room / CGFloat(natural.count)
        while true {
            let long = natural.filter { $0 > share }
            guard !long.isEmpty, long.count < natural.count else { break }
            let next = (room - long.reduce(0, +)) / CGFloat(natural.count - long.count)
            guard next < share else { break }
            share = next
        }
        return natural.map { max($0, share) }
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        super.willMove(toSuperview: newSuperview)
        if newSuperview == nil { collapseMore() }   // the panel lives in the superview
    }

    /// What was copied, for the paste chip's title.
    enum PasteOffer { case text, link }

    /// When set, the bar shows only a centred paste chip in place of the
    /// candidates, like the system keyboard's clipboard suggestion. No
    /// preview: reading the text would trigger iOS's paste prompt before the
    /// user asked.
    var pasteOffer: PasteOffer? {
        didSet {
            dismissToast()   // the controller clears this on every user action
            if pasteOffer != oldValue { rebuildForPaste() }
        }
    }

    /// A fresh copy mid-sentence: the chip takes the first free of the three slots
    /// beside the candidates, only while a slot is free, instead of replacing them.
    var pasteInline = false {
        didSet { if pasteInline != oldValue, pasteOffer != nil { rebuildForPaste() } }
    }

    private var pasteChipShown = false

    private func rebuildForPaste() {
        guard !showingSettings else { return }
        let suggestions = displayedSuggestions ?? [], highlight = displayedHighlight
        displayedSuggestions = nil   // defeat setSuggestions' no-change skip
        setSuggestions(suggestions, highlighting: highlight, quoting: displayedQuote, canTeach: displayedTeach)
    }

    /// Replace the displayed candidates. Typing closes the settings strip
    /// (mirrors the Android smartbar's setTyping behaviour). `highlighted`
    /// marks the auto-correction the space key would apply; `quoted` is drawn
    /// in quotes, the way iOS shows the typed word it is about to correct.
    /// `canTeach` adds a plus after the candidates, for a roman word the
    /// bar may not have the right Khmer for.
    func setSuggestions(_ suggestions: [String], highlighting highlighted: String? = nil,
                        quoting quoted: String? = nil, canTeach: Bool = false) {
        dismissToast()
        if !canTeach { teachHint?.removeFromSuperview() }
        if !showingSettings && displayedSuggestions == suggestions && displayedHighlight == highlighted
            && displayedQuote == quoted && displayedTeach == canTeach { return }
        showingSettings = false
        updateActionButton()
        displayedSuggestions = suggestions
        displayedHighlight = highlighted
        displayedQuote = quoted
        displayedTeach = canTeach
        finishMorph()
        let before = drawnWords()
        clearStack()

        // The candidates stay stored and come back once the chip is dismissed.
        let inlineChip = pasteInline && (1..<3).contains(suggestions.count) && !canTeach ? pasteOffer : nil
        if let pasteOffer, !pasteInline || (suggestions.isEmpty && !canTeach) {
            let chip = makePasteChip(pasteOffer, compact: false)
            stack.addArrangedSubview(chip)
            chip.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor).isActive = true
            return
        }
        if inlineChip == nil { pasteChipShown = false }
        // Morph each slot's word into its new one, as the iOS keyboard does.
        defer { morphWords(from: before) }
        guard !suggestions.isEmpty else { return }

        for (index, suggestion) in suggestions.enumerated() {
            let button = makeButton(suggestion, highlighted: suggestion == highlighted,
                                    quoted: suggestion == quoted)
            // A hairline between words, left out beside the highlighted word's pill.
            (button as? CandidateButton)?.showsDivider = index > 0
                && suggestion != highlighted && suggestions[index - 1] != highlighted
            stack.addArrangedSubview(button)
            // Up to three spread across the bar (sizeSlots); more pack at their own
            // width, like the iOS pinyin keyboard's.
            if suggestions.count <= 3 {
                let slot = button.widthAnchor.constraint(equalToConstant: button.intrinsicContentSize.width)
                slot.priority = .init(999)
                slot.isActive = true
                slots.append((slot, button.intrinsicContentSize.width))
            }
        }
        if let inlineChip {
            let chip = makePasteChip(inlineChip, compact: true)
            stack.addArrangedSubview(chip)
            chip.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, multiplier: 1 / 3).isActive = true
        }
        if canTeach {
            let plus = makeTeachButton()
            stack.addArrangedSubview(plus)
            plus.widthAnchor.constraint(equalToConstant: Self.teachWidth).isActive = true
            if !UserDefaults.standard.bool(forKey: Self.teachHintSeenKey) {
                UserDefaults.standard.set(true, forKey: Self.teachHintSeenKey)
                teachHint = showToast(SharedStore.localized("Not the word you want? Tap + to type the Khmer"), for: 4)
                toast = nil
            }
        }
    }

    private func makeTeachButton() -> UIButton {
        let plus = UIButton(type: .system)
        plus.setImage(UIImage(systemName: "plus", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
        plus.tintColor = theme.textOnPlate
        plus.accessibilityLabel = SharedStore.localized("Type the Khmer word")
        plus.addTarget(self, action: #selector(teachTapped), for: .touchUpInside)
        return plus
    }

    @objc private func teachTapped() {
        teachHint?.removeFromSuperview()
        delegate?.suggestionBarDidRequestTeach(self)
    }

    private func clearStack() {
        collapseMore()
        slots = []
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        scrollView.setContentOffset(.zero, animated: false)
        setNeedsLayout()   // re-check whether the chevron is needed
    }

    // MARK: - More suggestions

    @objc private func moreTapped() {
        if morePanel != nil { collapseMore() } else { expandMore() }
    }

    /// The candidates the bar can't show whole, and whether the trailing plus
    /// is off it too: what the more panel would add. The bar at its start.
    private func hiddenFromBar(_ suggestions: [String]) -> (pairs: [(String, UIButton)], teachHidden: Bool) {
        let visible = CGRect(origin: .zero, size: scrollView.bounds.size).insetBy(dx: -1, dy: -1)
        let buttons = stack.arrangedSubviews.compactMap { $0 as? UIButton }
        let pairs = zip(suggestions, buttons)
            .filter { let text = $1.titleLabel ?? $1   // padding may slip under the chevron
                      return !visible.contains(text.convert(text.bounds, to: scrollView)) }
        // The plus trails the candidates, so a long list pushes it off the
        // bar: it ends the expanded list too ("none of these").
        let teachHidden = displayedTeach && (stack.arrangedSubviews.last.map {
            !visible.contains($0.convert($0.bounds, to: scrollView)) } ?? false)
        return (Array(pairs), teachHidden)
    }

    /// Lay the candidates not fully visible in the bar out in a grid covering
    /// the keys, below the bar.
    private func expandMore() {
        guard let superview, let suggestions = displayedSuggestions else { return }
        scrollView.setContentOffset(.zero, animated: false)   // before measuring what the bar hides
        let (restPairs, teachHidden) = hiddenFromBar(suggestions)
        let rest = restPairs.map(\.0)
        guard !rest.isEmpty || teachHidden else { return }

        // Grouped by script, ranked within each: the script the panel leads
        // with first, then the other, emoji last. The bar keeps them
        // interleaved, to offer the best of both.
        func script(_ word: String) -> Int {
            if word.unicodeScalars.first?.properties.isEmojiPresentation == true { return 2 }
            return TypingEngine.containsKhmer(word) ? 0 : 1
        }
        let lead = rest.map(script).first { $0 != 2 } ?? 0
        let order = [lead, 1 - lead, 2]
        let grouped = order.flatMap { group in rest.filter { script($0) == group } }

        // Equal-width columns, so the words line up from row to row; the
        // column count fits the widest word. Each group starts a row.
        var panelButtons: [String: UIButton] = [:]
        var groups: [[UIButton]] = []
        var previous: Int?
        for word in grouped {
            let button = makeButton(word, highlighted: word == displayedHighlight, quoted: word == displayedQuote)
            if panelButtons[word] == nil { panelButtons[word] = button }
            let group = script(word)
            if previous != group { groups.append([]) }
            previous = group
            groups[groups.count - 1].append(button)
        }
        var panelPlus: UIButton?
        if teachHidden {
            let plus = makeTeachButton()
            panelPlus = plus
            if groups.isEmpty { groups.append([]) }
            groups[groups.count - 1].append(plus)
        }
        let widest = groups.joined().map { $0.intrinsicContentSize.width }.max() ?? bounds.width
        let columns = max(1, min(4, Int(bounds.width / max(widest, 1))))
        let rows = UIStackView()
        rows.axis = .vertical
        rows.translatesAutoresizingMaskIntoConstraints = false
        for group in groups {
            for start in stride(from: 0, to: group.count, by: columns) {
                var cells: [UIView] = Array(group[start..<min(start + columns, group.count)])
                while cells.count < columns { cells.append(UIView()) }
                let row = UIStackView(arrangedSubviews: cells)
                row.distribution = .fillEqually
                row.heightAnchor.constraint(equalToConstant: Self.preferredHeight).isActive = true
                rows.addArrangedSubview(row)
            }
        }
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hideEdgeBlur()
        scroll.addSubview(rows)
        let panel = UIView()
        panel.backgroundColor = theme.plate
        panel.clipsToBounds = true
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(scroll)
        superview.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: superview.bottomAnchor),
            scroll.topAnchor.constraint(equalTo: panel.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            rows.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            rows.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
        morePanel = panel
        delegate?.suggestionBarDidToggleMore(self)
        scrollView.isScrollEnabled = false   // the panel already lists everything the bar hides
        superview.layoutIfNeeded()
        // The bar keeps only the words it fits whole, like the iOS pinyin
        // keyboard's; the ones cut off at the edge fly down to their place
        // in the panel.
        var moves: [(UIView, UIView, CGRect)] = []
        var cut = restPairs.map { ($0.1 as UIView, panelButtons[$0.0] as UIView?) }
        if teachHidden, let last = stack.arrangedSubviews.last { cut.append((last, panelPlus)) }
        for (barView, target) in cut {
            let frame = barView.convert(barView.bounds, to: superview)
            if let target, frame.intersects(convert(scrollView.frame, to: superview)),
               let ghost = barView.snapshotView(afterScreenUpdates: false) {
                ghost.frame = frame
                superview.addSubview(ghost)
                target.alpha = 0
                moves.append((ghost, target, target.convert(target.bounds, to: superview)))
            }
            barView.alpha = 0
        }
        hiddenInBar = cut.map(\.0)
        // Fade in while the words drop into place; the chevron turns up.
        panel.alpha = 0
        scroll.transform = Self.moreSlide
        UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseOut, animations: {
            panel.alpha = 1
            scroll.transform = .identity
            self.moreButton.imageView?.transform = CGAffineTransform(rotationAngle: .pi)
            moves.forEach { ghost, _, end in ghost.frame = end }
        }, completion: { _ in
            moves.forEach { ghost, target, _ in target.alpha = 1; ghost.removeFromSuperview() }
        })
    }

    private func collapseMore() {
        guard let panel = morePanel else { return }
        morePanel = nil
        delegate?.suggestionBarDidToggleMore(self)
        scrollView.isScrollEnabled = true
        panel.isUserInteractionEnabled = false   // let the keys through at once
        let hidden = hiddenInBar
        hiddenInBar = []
        UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseIn, animations: {
            hidden.forEach { $0.alpha = 1 }
            panel.alpha = 0
            panel.subviews.first?.transform = Self.moreSlide
            self.moreButton.imageView?.transform = .identity
        }, completion: { _ in panel.removeFromSuperview() })
        setNeedsLayout()
    }

    private static let moreSlide = CGAffineTransform(translationX: 0, y: -16)

    private var messageTap: (() -> Void)?

    @objc private func messageTapped() { messageTap?() }

    /// Show a short notice in place of the candidates until the next update;
    /// tapping it runs `onTap`.
    func showMessage(_ text: String, onTap: (() -> Void)? = nil) {
        dismissToast()
        showingSettings = false
        updateActionButton()
        displayedSuggestions = nil   // defeat setSuggestions' no-change skip
        clearStack()
        let label = UILabel()
        label.text = text
        label.textColor = .label
        label.font = KeyboardFont.current.font(for: text, size: 13)
        label.numberOfLines = 2
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        messageTap = onTap
        if onTap != nil {
            label.isUserInteractionEnabled = true
            label.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(messageTapped)))
        }
        stack.addArrangedSubview(label)
        label.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -8).isActive = true
    }

    /// The mic shows the app's dictation: orange while it holds the microphone (like the
    /// system's indicator), a red waveform while listening, when a tap finishes.
    enum DictationMic { case off, on, listening }
    private var dictationMic = DictationMic.off
    func setDictationMic(_ mic: DictationMic) {
        guard mic != dictationMic else { return }
        dictationMic = mic
        updateActionButton()
    }

    /// Also called when the keyboard appears: dictation may have been turned off in the app.
    func updateActionButton() {
        let mic = showingSettings ? .off : dictationMic
        // With dictation off there is no mic; the gear still shows in quick settings.
        let shown = showingSettings || mic != .off || SharedStore.dictationEnabled
        actionButton.isHidden = !shown
        actionWidth.constant = shown ? 44 : 0
        actionButton.tintColor = mic == .listening ? .systemRed : mic == .on ? .systemOrange : theme.textOnPlate
        actionButton.setImage(UIImage(systemName: showingSettings ? "gearshape" : mic == .listening ? "waveform" : mic == .on ? "mic.fill" : "mic",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: showingSettings ? 19 : 16,
                                                            weight: showingSettings ? .medium : .regular)), for: .normal)
        actionButton.accessibilityLabel = SharedStore.localized(showingSettings ? "Settings" : mic == .listening ? "Finish dictation" : "Dictation")
    }

    @objc private func actionTapped() {
        collapseMore()
        if showingSettings { delegate?.suggestionBarDidRequestSettings(self) }
        else { delegate?.suggestionBarDidRequestDictation(self) }
    }

    // MARK: - Quick settings strip

    @objc private func logoTapped() {
        dismissToast()
        showingSettings.toggle()
        updateActionButton()
        if showingSettings {
            renderSettings()
        } else {
            // Settings may have changed — let the controller repopulate.
            delegate?.suggestionBarDidChangeSettings(self)
        }
    }

    /// Swipe down on the logo to hide the keyboard, like dragging a chat's
    /// messages down. The logo follows the finger so the gesture shows itself.
    @objc private func logoPanned(_ pan: UIPanGestureRecognizer) {
        let drop = max(0, pan.translation(in: self).y)
        switch pan.state {
        case .changed:
            logoButton.transform = CGAffineTransform(translationX: 0, y: drop)
            logoButton.alpha = max(0.3, 1 - drop / 60)
        case .ended where drop > 24 || pan.velocity(in: self).y > 600:
            logoButton.transform = .identity
            logoButton.alpha = 1
            delegate?.suggestionBarDidRequestDismiss(self)
        default:
            UIView.animate(withDuration: 0.2) {
                self.logoButton.transform = .identity
                self.logoButton.alpha = 1
            }
        }
    }

    /// Toggle chips for the Latin-input suggestion sources (the Android
    /// smartbar settings list opened from the logo button).
    private func renderSettings() {
        displayedSuggestions = nil
        displayedHighlight = nil
        displayedQuote = nil
        clearStack()
        // Compact toggles: a glyph each, bright when on and dimmed when off.
        stack.addArrangedSubview(makeToggle(text: "a→ក", label: SharedStore.localized("Roman → ខ្មែរ"),
                                            isOn: SharedStore.romanCorrectionEnabled) {
            SharedStore.romanCorrectionEnabled.toggle()
        })
        stack.addArrangedSubview(makeSeparator())
        // One toggle per Latin language, lettered like the iOS space bar's
        // language hint; turning one on adds it after the others.
        for language in LatinLanguage.allCases {
            stack.addArrangedSubview(makeToggle(text: language.chipLabel, label: language.displayName,
                                                isOn: SharedStore.latinLanguages.contains(language)) {
                var languages = SharedStore.latinLanguages
                if let index = languages.firstIndex(of: language) {
                    languages.remove(at: index)
                } else {
                    languages.append(language)
                }
                SharedStore.latinLanguages = languages
                AkkharaCorrector.shared.refreshIfNeeded()
                if SharedStore.swipeEnabled { SwipeEngine.shared.buildIfNeeded() }
            })
            stack.addArrangedSubview(makeSeparator())
        }
        stack.addArrangedSubview(makeToggle(symbol: "textformat.abc.dottedunderline",
                                            label: SharedStore.localized("Auto-Correct"),
                                            isOn: SharedStore.autoCorrectionEnabled) {
            SharedStore.autoCorrectionEnabled.toggle()
        })
        // Settings is pinned outside this scrolling strip.
        let spacer = UIView()
        spacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        stack.addArrangedSubview(spacer)
        let colors = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.delegate?.suggestionBarDidRequestColors(self)
        })
        colors.setImage(UIImage(systemName: "paintpalette"), for: .normal)
        colors.tintColor = theme.textOnPlate
        colors.contentEdgeInsets = UIEdgeInsets(top: 4, left: 12, bottom: 4, right: 12)
        colors.accessibilityLabel = SharedStore.localized("Theme")
        colors.accessibilityIdentifier = "paletteButton"
        stack.addArrangedSubview(makeSeparator())
        stack.addArrangedSubview(colors)
        if SharedStore.clipboardHistoryEnabled {
            let clipboard = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.delegate?.suggestionBarDidRequestClipboard(self)
            })
            clipboard.setImage(UIImage(systemName: "list.clipboard"), for: .normal)
            clipboard.tintColor = theme.textOnPlate
            clipboard.contentEdgeInsets = UIEdgeInsets(top: 4, left: 12, bottom: 4, right: 12)
            clipboard.accessibilityLabel = SharedStore.localized("Clipboard")
            stack.addArrangedSubview(makeSeparator())
            stack.addArrangedSubview(clipboard)
        }
    }

    private var toast: UILabel?
    /// The one-time pill pointing out the plus. Kept out of `toast` so the
    /// next keystroke doesn't clear it before it can be read.
    private weak var teachHint: UILabel?
    private static let teachHintSeenKey = "teach_hint_seen"

    /// Remove the toast at once: typing or any other action supersedes it.
    func dismissToast() {
        toast?.removeFromSuperview()
        toast = nil
    }

    /// A brief pill over the bar confirming what a toggle just did; the chips
    /// only dim, which doesn't say which setting changed.
    @discardableResult
    private func showToast(_ text: String, for duration: TimeInterval = 1) -> UILabel {
        dismissToast()
        teachHint?.removeFromSuperview()
        let label = PaddedLabel()
        label.text = text
        label.numberOfLines = 0
        label.font = KeyboardFont.current.font(for: text, size: 14, weight: .medium)
        label.textColor = .label
        label.backgroundColor = .secondarySystemBackground
        label.layer.cornerRadius = 12
        label.layer.masksToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false
        // Below the bar, over the keys, so the chips stay visible and tappable.
        (superview ?? self).addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.topAnchor.constraint(equalTo: bottomAnchor, constant: 6),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)
        ])
        toast = label
        UIView.animate(withDuration: 0.2, delay: duration, options: []) {
            label.alpha = 0
        } completion: { [weak self] _ in
            label.removeFromSuperview()
            if self?.toast === label { self?.toast = nil }
        }
        return label
    }

    /// A settings-strip toggle showing `text` (narrow, like the iOS space
    /// bar's language hint) or an SF Symbol; `label` is what VoiceOver reads.
    private func makeToggle(text: String? = nil, symbol: String? = nil, label: String,
                            isOn: Bool, onTap: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
            onTap()
            self?.renderSettings()   // refresh on/off states
            self?.showToast("\(label): \(SharedStore.localized(isOn ? "Off" : "On"))")
        })
        let color = isOn ? theme.textOnPlate : theme.subTextOnPlate.withAlphaComponent(0.5)
        if let text {
            // Latin in the narrow system face; Khmer in the font chosen in settings.
            let weight: UIFont.Weight = isOn ? .regular : .light
            let latin = UIFont.systemFont(ofSize: 18, weight: weight, width: .compressed)
            let title = NSMutableAttributedString()
            for character in text {
                let string = String(character)
                let khmer = string.unicodeScalars.contains(where: \.isKhmer)
                title.append(NSAttributedString(string: string, attributes: [
                    .font: khmer ? KeyboardFont.current.font(for: string, size: 18, weight: weight) : latin,
                    .foregroundColor: color
                ]))
            }
            button.setAttributedTitle(title, for: .normal)
        }
        if let symbol {
            button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(
                pointSize: 13, weight: isOn ? .regular : .light)), for: .normal)
            button.tintColor = color
        }
        button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)
        button.accessibilityLabel = label
        if isOn { button.accessibilityTraits.insert(.selected) }
        return button
    }

    // MARK: - Subview factories

    private func makeButton(_ title: String, highlighted: Bool = false, quoted: Bool = false) -> UIButton {
        let button = CandidateButton(type: .system)
        // The plain title stays set even in the highlighted case: display uses
        // the attributed title, but candidateTapped reads title(for:).
        button.setTitle(title, for: .normal)
        button.tag = Self.candidateTag
        // The highlighted word sits on a key-coloured pill, the rest on the plate.
        button.setTitleColor(highlighted ? theme.keyText : theme.textOnPlate, for: .normal)
        button.titleLabel?.font = KeyboardFont.current.font(for: title, size: 18)
        if highlighted {
            // The auto-correction reads as a selected chip, like the iOS
            // pinyin bar's: a rounded fill behind the word, no recolouring.
            let pill = UIView()
            pill.backgroundColor = theme.keyBackground
            pill.layer.cornerRadius = 8
            pill.isUserInteractionEnabled = false
            pill.translatesAutoresizingMaskIntoConstraints = false
            button.insertSubview(pill, at: 0)
            NSLayoutConstraint.activate([
                pill.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 2),
                pill.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2),
                pill.topAnchor.constraint(equalTo: button.topAnchor, constant: 4),
                pill.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -4)
            ])
        } else if quoted {
            button.setAttributedTitle(NSAttributedString(string: "«\(title)»", attributes: [
                .font: KeyboardFont.current.font(for: title, size: 18),
                .foregroundColor: theme.textOnPlate
            ]), for: .normal)
        }
        // A word shrinks to fit its slot; one still too long is clipped at the slot's edges
        // and centred, like the iOS bar's, rather than an ellipsis hiding the ending.
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = Self.minimumWordScale
        button.titleLabel?.lineBreakMode = .byClipping
        button.clipsToBounds = true
        button.dividerColor = theme.textOnPlate.withAlphaComponent(0.3)
        button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 12, bottom: 4, right: 12)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.addTarget(self, action: #selector(candidateTapped(_:)), for: .touchUpInside)
        // Holding a word offers its other cases and forgetting it; a tap still picks it.
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self, weak button] completion in
            completion(self?.wordMenuItems(for: button?.title(for: .normal) ?? "") ?? [])
        }])
        button.showsMenuAsPrimaryAction = false
        return button
    }

    /// The long-press menu of a candidate: its other cases (Latin words only)
    /// and, for a word the keyboard learned, "Forget".
    private func wordMenuItems(for word: String) -> [UIMenuElement] {
        guard !word.isEmpty else { return [] }
        var items: [UIMenuElement] = []
        if word.rangeOfCharacter(from: .letters) != nil, word.unicodeScalars.allSatisfy({ $0.isASCII || $0.properties.isCased }) {
            let variants = [
                ("Capitalize", word.prefix(1).uppercased() + word.dropFirst()),
                ("ALL CAPS", word.uppercased()),
                ("lowercase", word.lowercased())
            ]
            for (title, variant) in variants where variant != word {
                items.append(UIAction(title: SharedStore.localized(title)) { [weak self] _ in
                    guard let self else { return }
                    self.delegate?.suggestionBar(self, didSelect: variant)
                })
            }
        }
        if delegate?.suggestionBar(self, isLearned: word) == true {
            items.append(UIAction(title: SharedStore.localized("Forget"), image: UIImage(systemName: "trash"),
                                  attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                self.delegate?.suggestionBar(self, didRequestForget: word)
            })
        }
        return items
    }

    /// A capsule centred in the bar: Akkhara keycap badge, bold "Text"/"Link"
    /// title and a "Paste from clipboard" subtitle. Pops in with a spring.
    private func makePasteChip(_ offer: PasteOffer, compact: Bool) -> UIView {
        let isLink = offer == .link
        let title = SharedStore.localized(isLink ? "Link" : "Text")
        // Khmer lines are taller, so its type is slightly smaller.
        let khmer = title.unicodeScalars.contains(where: \.isKhmer)
        let subtitle = SharedStore.localized(compact ? "Paste" : "Paste from clipboard")
        let titleFont = KeyboardFont.current.font(for: title, size: khmer ? 14 : 15, weight: .semibold)
        let subtitleFont = KeyboardFont.current.font(for: subtitle, size: khmer ? 10 : 11, weight: .medium)
        let chipHeight = Self.tileSize + 2 * Self.tileInset
        let badge = UIImage(named: isLink ? "ClipboardLinkBadge" : "ClipboardTextBadge")?
            .withRenderingMode(.alwaysOriginal)
        var config = UIButton.Configuration.filled()
        if !khmer {
            config.image = badge
            config.imagePadding = 10
            config.titleAlignment = .leading
            config.titlePadding = 0
            config.titleLineBreakMode = .byTruncatingTail // the compact chip wrapped "Text" into "Te / xt"
            config.attributedTitle = AttributedString(title, attributes: AttributeContainer([
                .font: titleFont, .foregroundColor: theme.textOnPlate]))
            config.attributedSubtitle = AttributedString(subtitle, attributes: AttributeContainer([
                .font: subtitleFont, .foregroundColor: theme.subTextOnPlate]))
        }
        config.baseBackgroundColor = theme.keyBackground
        // Keep the badge and chip spacing consistent with the Android paste chip.
        config.cornerStyle = .fixed
        config.background.cornerRadius = Self.tileRadius + Self.tileInset
        config.contentInsets = NSDirectionalEdgeInsets(top: Self.tileInset, leading: Self.tileInset,
                                                       bottom: Self.tileInset, trailing: 16)
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.delegate?.suggestionBarDidPasteClipboard(self)
        })
        // Press feedback: shrink slightly while held.
        button.configurationUpdateHandler = { button in
            UIView.animate(withDuration: 0.12) {
                button.transform = button.isHighlighted ? CGAffineTransform(scaleX: 0.95, y: 0.95) : .identity
            }
        }
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = theme.isDark ? 0 : 0.12
        button.layer.shadowRadius = 3
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.accessibilityLabel = SharedStore.localized("Paste")
        button.translatesAutoresizingMaskIntoConstraints = false
        if khmer {
            // Khmer fonts carry tall line boxes that a button's own title layout can't tighten:
            // lay the badge and two fixed-height lines out by hand, letting glyphs overhang.
            func line(_ text: String, _ font: UIFont, _ colour: UIColor) -> UILabel {
                let label = UILabel()
                label.text = text
                label.font = font
                label.textColor = colour
                label.lineBreakMode = .byTruncatingTail
                label.heightAnchor.constraint(equalToConstant: ceil(font.pointSize * 1.3)).isActive = true
                return label
            }
            let lines = UIStackView(arrangedSubviews: [line(title, titleFont, theme.textOnPlate),
                                                       line(subtitle, subtitleFont, theme.subTextOnPlate)])
            lines.axis = .vertical
            lines.alignment = .leading
            let badgeView = UIImageView(image: badge)
            badgeView.widthAnchor.constraint(equalToConstant: Self.tileSize).isActive = true
            badgeView.heightAnchor.constraint(equalToConstant: Self.tileSize).isActive = true
            let row = UIStackView(arrangedSubviews: [badgeView, lines])
            row.spacing = 10
            row.alignment = .center
            row.isUserInteractionEnabled = false
            row.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: Self.tileInset),
                row.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -16),
                row.centerYAnchor.constraint(equalTo: button.centerYAnchor)
            ])
        }

        let container = UIView()
        container.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            button.heightAnchor.constraint(equalToConstant: chipHeight),
            button.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 4),
            button.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -4)
        ])
        // Beside candidates the chip fills its slot, like the words around it.
        if compact {
            button.widthAnchor.constraint(equalTo: container.widthAnchor, constant: -8).isActive = true
        }
        // Pop in once; later rebuilds, as the candidates change, keep it still.
        if !pasteChipShown {
            button.alpha = 0
            button.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.65,
                           initialSpringVelocity: 0.5) {
                button.alpha = 1
                button.transform = .identity
            }
        }
        pasteChipShown = true
        return container
    }

    private static let tileSize: CGFloat = 28
    private static let tileInset: CGFloat = 4
    private static let tileRadius: CGFloat = 8

    private func makeSeparator() -> UIView {
        let line = UIView()
        line.backgroundColor = theme.subTextOnPlate.withAlphaComponent(0.4)
        line.translatesAutoresizingMaskIntoConstraints = false
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        let container = UIView()
        container.addSubview(line)
        NSLayoutConstraint.activate([
            line.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            line.heightAnchor.constraint(equalTo: container.heightAnchor, multiplier: 0.5),
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])
        return container
    }

    // MARK: - Word morph

    private static let candidateTag = 0x5743
    fileprivate static let minimumWordScale: CGFloat = 0.6
    private var morphViews: [UIView] = []
    private var morphLabels: [UILabel] = []

    /// The words in the bar's visible slots, left to right.
    private func drawnWords() -> [DrawnWord?] {
        stack.arrangedSubviews
            .filter { $0.tag == Self.candidateTag && $0.convert($0.bounds, to: self).intersects(scrollView.frame) }
            .map { DrawnWord(($0 as? UIButton)?.titleLabel, in: self) }
    }

    /// Like the iOS keyboard, each slot's word becomes its new one letter by
    /// letter: the letters both share slide to where they now sit, the old
    /// rest fades out and the new rest fades in.
    private func morphWords(from before: [DrawnWord?]) {
        layoutIfNeeded()
        let after = drawnWords()
        let labels = stack.arrangedSubviews.prefix(after.count).compactMap { ($0 as? UIButton)?.titleLabel }
        let shift = scrollView.convert(CGPoint.zero, from: self)
        var moves: [(UIView, CGRect)] = [], fadeOut: [UIView] = [], fadeIn: [UIView] = []
        func add(_ view: UIView) {
            view.frame = view.frame.offsetBy(dx: shift.x, dy: shift.y)
            scrollView.addSubview(view)
            morphViews.append(view)
        }
        for i in 0..<max(before.count, after.count) {
            let old = i < before.count ? before[i] : nil, new = i < after.count ? after[i] : nil
            guard let old, let new else {
                if let old { let v = old.piece(old.text.startIndex..<old.text.endIndex); add(v); fadeOut.append(v) }
                if let new { let v = new.piece(new.text.startIndex..<new.text.endIndex); add(v); v.alpha = 0; fadeIn.append(v) }
                continue
            }
            let a = Array(old.text), b = Array(new.text)
            var p = 0, s = 0
            while p < min(a.count, b.count), a[p] == b[p] { p += 1 }
            while s < min(a.count, b.count) - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
            let oa = old.text.index(old.text.startIndex, offsetBy: p), ob = old.text.index(old.text.endIndex, offsetBy: -s)
            let na = new.text.index(new.text.startIndex, offsetBy: p), nb = new.text.index(new.text.endIndex, offsetBy: -s)
            for (from, to) in [(old.text.startIndex..<oa, new.text.startIndex..<na), (ob..<old.text.endIndex, nb..<new.text.endIndex)]
            where !from.isEmpty {
                let v = old.piece(from); add(v)
                moves.append((v, new.piece(to).frame.offsetBy(dx: shift.x, dy: shift.y)))
            }
            if oa < ob { let v = old.piece(oa..<ob); add(v); fadeOut.append(v) }
            if na < nb { let v = new.piece(na..<nb); add(v); v.alpha = 0; fadeIn.append(v) }
        }
        guard !morphViews.isEmpty else { return }
        labels.forEach { $0.alpha = 0 }
        morphLabels = labels
        let views = morphViews
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: {
            moves.forEach { $0.0.frame = $0.1 }
            fadeOut.forEach { $0.alpha = 0 }
            fadeIn.forEach { $0.alpha = 1 }
        }, completion: { _ in
            guard views.first.map({ self.morphViews.contains($0) }) ?? false else { return }
            self.finishMorph()
        })
    }

    /// Jump an unfinished morph to its end, before the bar changes again.
    private func finishMorph() {
        morphViews.forEach { $0.removeFromSuperview() }
        morphLabels.forEach { $0.alpha = 1 }
        morphViews = []
        morphLabels = []
    }

    @objc private func candidateTapped(_ sender: UIButton) {
        guard let title = sender.title(for: .normal), !title.isEmpty else { return }
        collapseMore()
        delegate?.suggestionBar(self, didSelect: title)
    }
}

extension SuggestionBarView {
    /// The dismiss pan claims only mostly-downward drags that start in the
    /// logo's slot (the full bar height), so taps still open settings and
    /// the candidates still scroll sideways.
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let pan = gesture as? UIPanGestureRecognizer, pan.view === self else {
            return super.gestureRecognizerShouldBegin(gesture)
        }
        let v = pan.velocity(in: self)
        return pan.location(in: self).x <= logoButton.frame.maxX + 6 && v.y > abs(v.x)
    }
}

/// A candidate's word as drawn, cut into pieces for the morph.
private struct DrawnWord {
    let text: String
    let image: UIImage
    /// The label's frame, in the bar's coordinates.
    let frame: CGRect
    private let line: CTLine
    private let scale: CGFloat, inset: CGFloat

    init?(_ label: UILabel?, in bar: UIView) {
        // A word wider than its slot is clipped there, so it doesn't morph.
        guard let label, let attributed = label.attributedText, attributed.length > 0,
              label.bounds.width > 0, label.alpha > 0,
              label.bounds.width <= (label.superview?.bounds.width ?? .infinity) else { return nil }
        text = attributed.string
        frame = label.convert(label.bounds, to: bar)
        image = UIGraphicsImageRenderer(bounds: label.bounds).image { label.layer.render(in: $0.cgContext) }
        line = CTLineCreateWithAttributedString(attributed)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        scale = min(1, label.bounds.width / width)   // adjustsFontSizeToFitWidth
        inset = max(0, (label.bounds.width - width) / 2)
    }

    /// The letters in `range`, cut from the drawing, where they are drawn.
    /// The first and last pieces run to the label's edges, to keep overhangs.
    func piece(_ range: Range<String.Index>) -> UIView {
        func x(_ index: String.Index) -> CGFloat {
            if index == text.startIndex { return frame.minX }
            if index == text.endIndex { return frame.maxX }
            let offset = CTLineGetOffsetForStringIndex(line, text.utf16.distance(from: text.startIndex, to: index), nil)
            return frame.minX + inset + offset * scale
        }
        let lo = x(range.lowerBound), hi = max(lo, x(range.upperBound))
        let view = UIView(frame: CGRect(x: lo, y: frame.minY, width: hi - lo, height: frame.height))
        view.isUserInteractionEnabled = false
        view.layer.contents = image.cgImage
        view.layer.contentsScale = image.scale
        view.layer.contentsRect = CGRect(x: (lo - frame.minX) / frame.width, y: 0,
                                         width: (hi - lo) / frame.width, height: 1)
        return view
    }
}

/// A candidate whose word is wider than the button overflows both sides equally.
/// It can show a hairline at its leading edge, the iOS bar's separator between words.
private final class CandidateButton: UIButton {
    var dividerColor = UIColor.separator { didSet { divider.backgroundColor = dividerColor.cgColor } }
    var showsDivider = false { didSet { divider.isHidden = !showsDivider } }
    private let divider = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        divider.isHidden = true
        layer.addSublayer(divider)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        divider.backgroundColor = dividerColor.cgColor
        divider.frame = CGRect(x: 0, y: 10, width: 0.5, height: max(0, bounds.height - 20))
        guard let label = titleLabel else { return }
        let width = label.intrinsicContentSize.width * SuggestionBarView.minimumWordScale   // as small as it shrinks
        if width > label.frame.width {
            label.frame = CGRect(x: (bounds.width - width) / 2, y: label.frame.minY, width: width, height: label.frame.height)
        }
    }
}

private final class PaddedLabel: UILabel {
    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 24, height: size.height + 12)
    }
    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)))
    }
}

extension UIScrollView {
    /// iOS 26+ blurs a scroll view's top and bottom edges, smearing the upper
    /// vowels of Khmer words in the first row (and whole rows this short).
    func hideEdgeBlur() {
        if #available(iOS 26.0, *) {
            topEdgeEffect.isHidden = true
            bottomEdgeEffect.isHidden = true
        }
    }
}
