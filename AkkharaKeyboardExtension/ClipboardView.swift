//
//  ClipboardView.swift
//  AkkharaKeyboardExtension
//
//  The clipboard panel opened from the quick-settings strip: pinned snippets,
//  then recent copies, over the keys below the suggestion bar. Tap one to
//  type it; pin or delete it from its row. Along the bottom, ABC closes the
//  panel and a hint links to iOS's "Paste from Other Apps" setting.
//

import UIKit

protocol ClipboardViewDelegate: AnyObject {
    func clipboardView(_ view: ClipboardView, didPick text: String)
    /// The hint was tapped: open the app's page in Settings.
    func clipboardViewDidRequestSettings(_ view: ClipboardView)
}

final class ClipboardView: UIView {

    weak var delegate: ClipboardViewDelegate?

    private let theme: KeyboardTheme
    private let rows = UIStackView()
    private let scroll = UIScrollView()
    private let emptyLabel = UILabel()

    /// `alphabetKey` is an ordinary key handled by the controller, so it
    /// clicks and closes the panel like the emoji panel's.
    init(theme: KeyboardTheme, alphabetKey: KeyButton, hint: String) {
        self.theme = theme
        super.init(frame: .zero)
        backgroundColor = theme.plate

        rows.axis = .vertical
        rows.spacing = 6
        rows.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(rows)
        scroll.alwaysBounceVertical = true

        emptyLabel.text = SharedStore.localized("Text you copy while this keyboard is open shows here. Add snippets in the Akkhara Keyboard app.")
        emptyLabel.textColor = theme.subTextOnPlate
        emptyLabel.font = KeyboardFont.current.font(for: emptyLabel.text ?? "", size: 14)
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center

        let hintButton = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.delegate?.clipboardViewDidRequestSettings(self)
        })
        hintButton.setTitle(hint, for: .normal)
        hintButton.setTitleColor(theme.subTextOnPlate, for: .normal)
        hintButton.titleLabel?.font = KeyboardFont.current.font(for: hint, size: 12)
        hintButton.titleLabel?.numberOfLines = 2
        hintButton.titleLabel?.adjustsFontSizeToFitWidth = true
        hintButton.titleLabel?.minimumScaleFactor = 0.8
        hintButton.contentHorizontalAlignment = .leading

        let bottomBar = UIStackView(arrangedSubviews: [alphabetKey, hintButton])
        bottomBar.spacing = 8
        bottomBar.isLayoutMarginsRelativeArrangement = true
        bottomBar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 6, trailing: 8)

        let column = UIStackView(arrangedSubviews: [scroll, bottomBar])
        column.axis = .vertical
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 6),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -6),
            rows.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 8),
            rows.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -8),
            bottomBar.heightAnchor.constraint(equalToConstant: 50),
            alphabetKey.widthAnchor.constraint(equalToConstant: 50)
        ])
        reload()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Show what the App Group holds now.
    func reload() {
        let items = ClipboardHistory.pruned(SharedStore.clipboardItems)
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if items.isEmpty {
            rows.addArrangedSubview(emptyLabel)
            emptyLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        }
        for item in items {
            rows.addArrangedSubview(makeRow(item))
        }
    }

    private func makeRow(_ item: ClipboardItem) -> UIView {
        // A configuration button sizes itself to its wrapped title; a legacy
        // one measures a single line and clips the second.
        var config = UIButton.Configuration.plain()
        config.title = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        config.baseForegroundColor = theme.textOnPlate
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 4)
        config.titleLineBreakMode = .byTruncatingTail
        let font = KeyboardFont.current.font(for: item.text, size: 16)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = font
            return attributes
        }
        let text = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.delegate?.clipboardView(self, didPick: item.text)
        })
        // Shown on one line per line of the copy, at most two.
        text.titleLabel?.numberOfLines = 2
        text.contentHorizontalAlignment = .leading
        text.accessibilityHint = SharedStore.localized("Paste")

        // Found again by text: the list may have changed since it was shown.
        let pin = iconButton(item.pinned ? "pin.fill" : "pin",
                             label: SharedStore.localized(item.pinned ? "Unpin" : "Pin")) {
            let items = ClipboardHistory.pruned(SharedStore.clipboardItems)
            guard let index = items.firstIndex(where: { $0.text == item.text }) else { return }
            SharedStore.clipboardItems = ClipboardHistory.settingPin(!item.pinned, at: index, in: items)
        }
        let delete = iconButton("xmark", label: SharedStore.localized("Delete")) {
            SharedStore.clipboardItems = SharedStore.clipboardItems.filter { $0.text != item.text }
        }
        let row = UIStackView(arrangedSubviews: [text, pin, delete])
        row.backgroundColor = theme.keyBackground
        row.layer.cornerRadius = 8
        row.layer.cornerCurve = .continuous
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return row
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
            action()
            self?.reload()
        })
        button.setImage(UIImage(systemName: symbol, withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)), for: .normal)
        button.tintColor = theme.subTextOnPlate
        button.accessibilityLabel = label
        button.widthAnchor.constraint(equalToConstant: 40).isActive = true
        return button
    }
}
