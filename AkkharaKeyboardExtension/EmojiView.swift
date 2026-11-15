//
//  EmojiView.swift
//  AkkharaKeyboardExtension
//
//  The emoji panel opened by the emoji key. A third-party keyboard can't
//  switch to the system emoji keyboard (iOS only offers "next keyboard"), so
//  this is our own, laid out like the system one: recently used emoji, then
//  its categories, in a grid that pages sideways, with a tab for each along
//  the bottom between a plain ABC and delete. Like the system one,
//  tapping the search field shrinks the panel to a field and one row of
//  results above the letter keys; the controller routes key presses into
//  `query` while `isSearching`.
//

import UIKit

protocol EmojiViewDelegate: AnyObject {
    func emojiView(_ view: EmojiView, didPick emoji: String)
    /// `isSearching` changed; the controller swaps the keys in or out.
    func emojiViewDidChangeSearching(_ view: EmojiView)
}

final class EmojiView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {

    weak var delegate: EmojiViewDelegate?

    private(set) var isSearching = false
    var query = "" {
        didSet {
            updateSearchField()
            reloadSections()
            collection.setContentOffset(CGPoint(x: -collection.contentInset.left, y: 0), animated: false)
        }
    }

    private let theme: KeyboardTheme
    /// Recently picked emoji, newest first. Read once when the panel opens so
    /// picking from the Recents row doesn't reshuffle it under the finger.
    private static let recentsKey = "emoji_recents"
    private let recents = (UserDefaults.standard.stringArray(forKey: EmojiView.recentsKey) ?? [])
        .compactMap { EmojiCatalog.byText[$0] }
    /// Browsing: recents, then each category. Searching: the results.
    private var sections: [[EmojiCatalog.Emoji]] = []
    private var tabs: [UIButton] = []
    /// The skin tones of the emoji being held.
    private var tonePopup: KeyAlternatesPopup?
    private var heldEmoji: EmojiCatalog.Emoji?
    /// The skin tone last picked for each emoji, shown and typed in its place
    /// from then on, like the system keyboard.
    private static let skinTonesKey = "emoji_skin_tones"
    private var skinTones = UserDefaults.standard.dictionary(forKey: EmojiView.skinTonesKey) as? [String: String] ?? [:]
    private let layout = UICollectionViewFlowLayout()
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
    /// Height of the field's row; the controller sizes the bar from it.
    static let searchRowHeight: CGFloat = 52

    /// Panel height for four 45pt rows between the field and the category
    /// bar; like the system panel, it stands taller than the letter keys.
    static let browsingHeight: CGFloat = searchRowHeight + 4 * 45 + bottomBarHeight
    private static let bottomBarHeight: CGFloat = 50
    private let searchField = CapsuleView()
    private let queryLabel = UILabel()
    private let placeholderLabel = UILabel()
    /// A blinking caret after the query, or before the placeholder.
    private let caret = UIView()
    private let cancelButton = UIButton(type: .system)
    private let bottomBar = UIStackView()

    /// `alphabetKey` and `backspaceKey` are ordinary keys handled by the
    /// controller, so they click, repeat and close the panel like any other.
    init(theme: KeyboardTheme, alphabetKey: KeyButton, backspaceKey: KeyButton) {
        self.theme = theme
        super.init(frame: .zero)
        backgroundColor = theme.plate

        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)))
        icon.tintColor = theme.subTextOnPlate
        icon.setContentHuggingPriority(.required, for: .horizontal)
        queryLabel.font = .systemFont(ofSize: 17)
        queryLabel.textColor = theme.textOnPlate
        // The end of a long query stays in view, next to the caret.
        queryLabel.lineBreakMode = .byTruncatingHead
        placeholderLabel.font = KeyboardFont.current.font(for: SharedStore.localized("Search Emoji"), size: 17)
        placeholderLabel.textColor = theme.subTextOnPlate
        placeholderLabel.text = SharedStore.localized("Search Emoji")
        placeholderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        caret.backgroundColor = tintColor
        caret.widthAnchor.constraint(equalToConstant: 2).isActive = true
        caret.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 0]
        blink.keyTimes = [0, 0.5]
        blink.calculationMode = .discrete
        blink.duration = 1
        blink.repeatCount = .infinity
        caret.layer.add(blink, forKey: "blink")
        let fieldStack = UIStackView(arrangedSubviews: [icon, queryLabel, caret, placeholderLabel, UIView()])
        fieldStack.spacing = 6
        fieldStack.setCustomSpacing(1, after: queryLabel)
        fieldStack.setCustomSpacing(1, after: caret)
        fieldStack.alignment = .center
        fieldStack.isUserInteractionEnabled = false
        fieldStack.translatesAutoresizingMaskIntoConstraints = false
        searchField.addSubview(fieldStack)
        NSLayoutConstraint.activate([
            fieldStack.leadingAnchor.constraint(equalTo: searchField.leadingAnchor, constant: 12),
            fieldStack.trailingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: -12),
            fieldStack.centerYAnchor.constraint(equalTo: searchField.centerYAnchor)
        ])
        searchField.backgroundColor = theme.keyBackground
        searchField.layer.cornerCurve = .continuous
        searchField.isAccessibilityElement = true
        searchField.accessibilityTraits = .searchField
        searchField.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(searchFieldTapped)))

        cancelButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        cancelButton.tintColor = theme.subTextOnPlate
        cancelButton.accessibilityLabel = SharedStore.localized("Cancel")
        cancelButton.addAction(UIAction { [weak self] _ in self?.setSearching(false) }, for: .touchUpInside)

        let searchRow = UIStackView(arrangedSubviews: [searchField, cancelButton])
        searchRow.spacing = 6
        searchRow.isLayoutMarginsRelativeArrangement = true
        searchRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 4, trailing: 8)

        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        collection.contentInset = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        collection.backgroundColor = .clear
        collection.showsVerticalScrollIndicator = false
        collection.showsHorizontalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.register(Cell.self, forCellWithReuseIdentifier: "emoji")
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdChanged(_:)))
        hold.minimumPressDuration = 0.35
        collection.addGestureRecognizer(hold)

        let icons = ["clock"] + EmojiCatalog.categories.map(\.icon)
        tabs = icons.enumerated().map { section, icon in
            let tab = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.scroll(toSection: section) })
            var config = UIButton.Configuration.plain()
            // dog is iOS 17+, newer than the deployment target.
            config.image = (UIImage(systemName: icon) ?? UIImage(systemName: "pawprint"))?
                .withConfiguration(UIImage.SymbolConfiguration(pointSize: 15))
            config.contentInsets = .zero
            config.cornerStyle = .capsule
            tab.configuration = config
            tab.widthAnchor.constraint(equalToConstant: 30).isActive = true
            tab.heightAnchor.constraint(equalToConstant: 30).isActive = true
            tab.accessibilityLabel = SharedStore.localized(section == 0 ? "Frequently Used" : EmojiCatalog.categories[section - 1].name)
            return tab
        }
        let tabStack = UIStackView(arrangedSubviews: tabs)
        tabStack.distribution = .equalSpacing
        tabStack.alignment = .center
        bottomBar.addArrangedSubview(alphabetKey)
        bottomBar.addArrangedSubview(tabStack)
        bottomBar.addArrangedSubview(backspaceKey)
        bottomBar.isLayoutMarginsRelativeArrangement = true
        bottomBar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 6, trailing: 4)

        let column = UIStackView(arrangedSubviews: [searchRow, collection, bottomBar])
        column.axis = .vertical
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            searchRow.heightAnchor.constraint(equalToConstant: Self.searchRowHeight),
            bottomBar.heightAnchor.constraint(equalToConstant: Self.bottomBarHeight),
            alphabetKey.widthAnchor.constraint(equalToConstant: 50),
            backspaceKey.widthAnchor.constraint(equalToConstant: 50)
        ])
        applyMode()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func searchFieldTapped() { setSearching(true) }

    /// The controller ends a search from the keys' emoji key.
    func setSearching(_ searching: Bool) {
        guard searching != isSearching else { return }
        isSearching = searching
        if !searching { query = "" }
        applyMode()
        delegate?.emojiViewDidChangeSearching(self)
    }

    /// Browsing: a grid over the whole keyboard. Searching: one row of
    /// results under the field.
    private func applyMode() {
        bottomBar.isHidden = isSearching
        cancelButton.isHidden = !isSearching
        updateSearchField()
        reloadSections()
    }

    private func reloadSections() {
        sections = isSearching ? [EmojiCatalog.search(query)] : [recents] + EmojiCatalog.categories.map(\.emoji)
        collection.reloadData()
        // With no recents the grid opens on the smileys.
        highlightTab(recents.isEmpty ? 1 : 0)
    }

    private func scroll(toSection section: Int) {
        UIDevice.current.playInputClick()
        let left = sections[section].isEmpty ? 0
            : layout.layoutAttributesForItem(at: IndexPath(item: 0, section: section))?.frame.minX ?? 0
        let inset = collection.contentInset
        let right = max(-inset.left, collection.contentSize.width + inset.right - collection.bounds.width)
        collection.setContentOffset(CGPoint(x: min(left - inset.left, right), y: 0), animated: false)
        highlightTab(section)
    }

    private func highlightTab(_ section: Int) {
        for (index, tab) in tabs.enumerated() {
            let selected = index == section
            tab.configuration?.baseForegroundColor = selected ? theme.textOnPlate : theme.subTextOnPlate
            tab.configuration?.background.backgroundColor = selected ? theme.subTextOnPlate.withAlphaComponent(0.2) : .clear
        }
    }

    /// Follow the scroll with the tab of the topmost visible section.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isSearching, scrollView.isTracking || scrollView.isDecelerating,
              let top = collection.indexPathsForVisibleItems.min() else { return }
        highlightTab(top.section)
    }

    private func updateSearchField() {
        queryLabel.text = query
        queryLabel.isHidden = query.isEmpty
        placeholderLabel.isHidden = !query.isEmpty
        caret.isHidden = !isSearching
        searchField.accessibilityValue = query.isEmpty ? placeholderLabel.text : query
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layout.invalidateLayout()
    }

    // MARK: - Collection

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emoji", for: indexPath) as! Cell
        let emoji = sections[indexPath.section][indexPath.item]
        cell.label.text = skinTones[emoji.text] ?? emoji.text
        cell.accessibilityLabel = emoji.name
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        CGSize(width: rowHeight, height: rowHeight)
    }

    /// Square cells in as many 40pt-or-taller rows as fit (four in portrait,
    /// like the system panel), one row while searching.
    private var rowHeight: CGFloat {
        let height = collection.bounds.height
        return isSearching ? height : height / max(1, (height / 40).rounded(.down))
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        insetForSectionAt section: Int) -> UIEdgeInsets {
        // A gap between categories, as on the system panel.
        UIEdgeInsets(top: 0, left: 0, bottom: 0, right: isSearching || sections[section].isEmpty ? 0 : 10)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        let emoji = sections[indexPath.section][indexPath.item]
        choose(skinTones[emoji.text] ?? emoji.text)
    }

    /// Holding an emoji that has skin tones shows them above it, default
    /// first; sliding onto one and lifting types it, like a key's alternates.
    @objc private func holdChanged(_ hold: UILongPressGestureRecognizer) {
        switch hold.state {
        case .began:
            guard let indexPath = collection.indexPathForItem(at: hold.location(in: collection)),
                  let cell = collection.cellForItem(at: indexPath) else { return }
            let emoji = sections[indexPath.section][indexPath.item]
            guard !emoji.skinTones.isEmpty else { return }
            let items = [emoji.text] + emoji.skinTones
            let popup = KeyAlternatesPopup(items: items, theme: theme)
            let cellFrame = cell.convert(cell.bounds, to: self)
            let width = min(cellFrame.width * CGFloat(items.count), bounds.width)
            popup.frame = CGRect(x: min(max(0, cellFrame.minX), bounds.width - width),
                                 y: max(0, cellFrame.minY - cellFrame.height - 4),
                                 width: width, height: cellFrame.height)
            addSubview(popup)
            tonePopup = popup
            heldEmoji = emoji
            collection.isScrollEnabled = false
            UIDevice.current.playInputClick()
            popup.updateSelection(at: hold.location(in: popup))
        case .changed:
            tonePopup?.updateSelection(at: hold.location(in: tonePopup))
        default:
            if hold.state == .ended, let tone = tonePopup?.selectedItem, let base = heldEmoji {
                skinTones[base.text] = tone == base.text ? nil : tone
                UserDefaults.standard.set(skinTones, forKey: Self.skinTonesKey)
                collection.reloadData()
                choose(tone)
            }
            tonePopup?.removeFromSuperview()
            tonePopup = nil
            heldEmoji = nil
            collection.isScrollEnabled = true
        }
    }

    private func choose(_ emoji: String) {
        var recent = UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? []
        recent.removeAll { $0 == emoji }
        recent.insert(emoji, at: 0)
        UserDefaults.standard.set(Array(recent.prefix(32)), forKey: Self.recentsKey)
        delegate?.emojiView(self, didPick: emoji)
    }

    /// Rounds itself whenever it is resized; our own `layoutSubviews` runs
    /// before the row's stack view has given the field its height.
    private final class CapsuleView: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = bounds.height / 2
        }
    }

    private final class Cell: UICollectionViewCell {
        let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            label.textAlignment = .center
            label.frame = contentView.bounds
            label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(label)
            isAccessibilityElement = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        /// Sized from the cell, not the collection: the panel changes height
        /// when search opens, after the cells have been configured.
        override func layoutSubviews() {
            super.layoutSubviews()
            label.font = .systemFont(ofSize: bounds.height * 0.72)
        }

        override var isHighlighted: Bool {
            didSet { contentView.alpha = isHighlighted ? 0.4 : 1 }
        }
    }
}
