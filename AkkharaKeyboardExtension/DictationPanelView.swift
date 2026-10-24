//
//  DictationPanelView.swift
//  AkkharaKeyboardExtension
//
//  Takes the place of the keys while the app is listening: cancel on the left,
//  finish on the right, the words so far in the middle.
//

import UIKit

final class DictationPanelView: UIView {

    var onCancel: (() -> Void)?
    var onFinish: (() -> Void)?

    private let theme: KeyboardTheme
    private let wave = UIImageView(image: UIImage(systemName: "waveform"))
    private let status = UILabel()
    private let words = UILabel()
    private let timing = UILabel()
    private let finish = UIButton(type: .system)

    init(theme: KeyboardTheme) {
        self.theme = theme
        super.init(frame: .zero)
        backgroundColor = theme.plate

        func round(_ symbol: String, filled: Bool, action: @escaping () -> Void) -> UIButton {
            let button = UIButton(type: .system, primaryAction: UIAction { _ in action() })
            var config = filled ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
            config.image = UIImage(systemName: symbol)
            config.cornerStyle = .capsule
            config.baseForegroundColor = filled ? theme.plate : theme.keyText
            config.baseBackgroundColor = filled ? theme.keyText : theme.keyText.withAlphaComponent(0.15)
            button.configuration = config
            return button
        }
        let cancel = round("xmark", filled: false) { [weak self] in self?.onCancel?() }
        cancel.accessibilityLabel = SharedStore.localized("Cancel")
        let done = round("checkmark", filled: true) { [weak self] in self?.onFinish?() }
        done.accessibilityLabel = SharedStore.localized("Done")

        wave.tintColor = theme.keyText
        wave.contentMode = .scaleAspectFit
        status.font = .systemFont(ofSize: 15, weight: .medium)
        status.textColor = theme.keyText
        status.textAlignment = .center
        words.font = .systemFont(ofSize: 20)
        words.textColor = theme.keyText
        words.numberOfLines = 3
        words.textAlignment = .center
        words.adjustsFontSizeToFitWidth = true
        words.minimumScaleFactor = 0.7
        timing.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        timing.textColor = theme.subLabelText
        timing.textAlignment = .center
        timing.numberOfLines = 2

        let top = UIStackView(arrangedSubviews: [cancel, UIView(), done])
        top.alignment = .center
        let middle = UIStackView(arrangedSubviews: [wave, status, words])
        middle.axis = .vertical
        middle.alignment = .fill
        middle.spacing = 8
        let column = UIStackView(arrangedSubviews: [top, middle, timing])
        column.axis = .vertical
        column.distribution = .equalSpacing
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            cancel.widthAnchor.constraint(equalToConstant: 56), cancel.heightAnchor.constraint(equalToConstant: 44),
            done.widthAnchor.constraint(equalToConstant: 56), done.heightAnchor.constraint(equalToConstant: 44),
            wave.heightAnchor.constraint(equalToConstant: 34),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(state: DictationLink.State, partial: String, timing text: String) {
        let listening = state == .listening
        status.text = SharedStore.localized(listening ? "Listening…" : state == .processing ? "Transcribing…" : "Dictation is on")
        words.text = partial
        timing.text = text
        wave.layer.removeAllAnimations()
        wave.alpha = 1
        if listening {
            UIView.animate(withDuration: 0.7, delay: 0, options: [.autoreverse, .repeat, .allowUserInteraction]) { self.wave.alpha = 0.35 }
        }
    }
}
