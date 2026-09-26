//
//  EmojiView.swift
//  AkkharaKeyboardExtension
//
//  The emoji panel opened by the emoji key. A third-party keyboard can't
//  switch to the system emoji keyboard (iOS only offers "next keyboard"), so
//  this is our own: recently used emoji, then the system keyboard's
//  categories, with a tab for each along the bottom. Like the system one,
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
            collection.setContentOffset(.zero, animated: false)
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
    private let searchField = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private let bottomBar = UIStackView()

    /// `alphabetKey` and `backspaceKey` are ordinary keys handled by the
    /// controller, so they click, repeat and close the panel like any other.
    init(theme: KeyboardTheme, alphabetKey: KeyButton, backspaceKey: KeyButton) {
        self.theme = theme
        super.init(frame: .zero)
        backgroundColor = theme.background

        var config = UIButton.Configuration.filled()
        config.image = UIImage(systemName: "magnifyingglass",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        config.imagePadding = 6
        config.baseBackgroundColor = theme.keyBackground
        config.baseForegroundColor = theme.subLabelText
        config.cornerStyle = .capsule
        searchField.configuration = config
        searchField.contentHorizontalAlignment = .leading
        searchField.addAction(UIAction { [weak self] _ in self?.setSearching(true) }, for: .touchUpInside)

        cancelButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        cancelButton.tintColor = theme.subLabelText
        cancelButton.accessibilityLabel = SharedStore.localized("Cancel")
        cancelButton.addAction(UIAction { [weak self] _ in self?.setSearching(false) }, for: .touchUpInside)

        let searchRow = UIStackView(arrangedSubviews: [searchField, cancelButton])
        searchRow.spacing = 6
        searchRow.isLayoutMarginsRelativeArrangement = true
        searchRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 2, trailing: 8)

        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        collection.backgroundColor = .clear
        collection.showsVerticalScrollIndicator = false
        collection.showsHorizontalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.register(Cell.self, forCellWithReuseIdentifier: "emoji")
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdChanged(_:)))
        hold.minimumPressDuration = 0.35
        collection.addGestureRecognizer(hold)
        collection.register(Header.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                            withReuseIdentifier: "header")

        let icons = ["clock"] + EmojiCatalog.categories.map(\.icon)
        tabs = icons.enumerated().map { section, icon in
            let tab = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.scroll(toSection: section) })
            tab.setImage(UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)), for: .normal)
            tab.accessibilityLabel = SharedStore.localized(section == 0 ? "Frequently Used" : EmojiCatalog.categories[section - 1].name)
            return tab
        }
        let tabStack = UIStackView(arrangedSubviews: tabs)
        tabStack.distribution = .fillEqually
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
            searchRow.heightAnchor.constraint(equalToConstant: 42),
            bottomBar.heightAnchor.constraint(equalToConstant: 50),
            alphabetKey.widthAnchor.constraint(equalToConstant: 50),
            backspaceKey.widthAnchor.constraint(equalToConstant: 50)
        ])
        applyMode()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setSearching(_ searching: Bool) {
        guard searching != isSearching else { return }
        isSearching = searching
        if !searching { query = "" }
        applyMode()
        delegate?.emojiViewDidChangeSearching(self)
    }

    /// Browsing: a vertical grid over the whole keyboard. Searching: one
    /// horizontal row of results under the field.
    private func applyMode() {
        layout.scrollDirection = isSearching ? .horizontal : .vertical
        bottomBar.isHidden = isSearching
        cancelButton.isHidden = !isSearching
        updateSearchField()
        reloadSections()
    }

    private func reloadSections() {
        sections = isSearching ? [EmojiCatalog.search(query)] : [recents] + EmojiCatalog.categories.map(\.emoji)
        collection.reloadData()
        highlightTab(0)
    }

    private func scroll(toSection section: Int) {
        UIDevice.current.playInputClick()
        let header = IndexPath(item: 0, section: section)
        let top = layout.layoutAttributesForSupplementaryView(ofKind: UICollectionView.elementKindSectionHeader,
                                                              at: header)?.frame.minY ?? 0
        let bottom = max(0, collection.contentSize.height - collection.bounds.height)
        collection.setContentOffset(CGPoint(x: 0, y: min(top, bottom)), animated: false)
        highlightTab(section)
    }

    private func highlightTab(_ section: Int) {
        for (index, tab) in tabs.enumerated() {
            tab.tintColor = index == section ? theme.keyText : theme.subLabelText
        }
    }

    /// Follow the scroll with the tab of the topmost visible section.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isSearching, scrollView.isTracking || scrollView.isDecelerating,
              let top = collection.indexPathsForVisibleItems.min() else { return }
        highlightTab(top.section)
    }

    private func updateSearchField() {
        let typing = isSearching && !query.isEmpty
        let title = typing ? query : SharedStore.localized("Search Emoji")
        searchField.configuration?.attributedTitle = AttributedString(title, attributes: AttributeContainer([
            .font: UIFont.systemFont(ofSize: 15),
            .foregroundColor: typing ? theme.keyText : theme.subLabelText
        ]))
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

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "header",
                                                                     for: indexPath) as! Header
        let name = indexPath.section == 0 ? "Frequently Used" : EmojiCatalog.categories[indexPath.section - 1].name
        header.label.text = SharedStore.localized(name).uppercased()
        header.label.textColor = theme.subLabelText
        return header
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        referenceSizeForHeaderInSection section: Int) -> CGSize {
        isSearching || sections[section].isEmpty ? .zero : CGSize(width: collectionView.bounds.width, height: 26)
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emoji", for: indexPath) as! Cell
        let emoji = sections[indexPath.section][indexPath.item]
        cell.label.text = skinTones[emoji.text] ?? emoji.text
        cell.label.font = .systemFont(ofSize: isSearching ? 28 : 32)
        cell.accessibilityLabel = emoji.name
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let bounds = collectionView.bounds
        if isSearching { return CGSize(width: bounds.height, height: bounds.height) }
        // At least 8 per row, like the system panel on a phone in portrait.
        let side = bounds.width / max(8, (bounds.width / 46).rounded(.down))
        return CGSize(width: side, height: side)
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

    private final class Header: UICollectionReusableView {
        let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.frame = bounds.insetBy(dx: 10, dy: 0)
            label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(label)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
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

        override var isHighlighted: Bool {
            didSet { contentView.alpha = isHighlighted ? 0.4 : 1 }
        }
    }
}
