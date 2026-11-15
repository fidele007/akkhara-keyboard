//
//  ColorEditorView.swift
//  AkkharaKeyboardExtension
//
//  Pick the keyboard's colours on the keyboard itself: a row of sample keys, a
//  Keys / Background switch, presets and red/green/blue sliders. The panel is
//  painted in the colours being chosen, so dragging a slider shows the result at
//  once; Done rebuilds the real keyboard with them.
//

import UIKit

protocol ColorEditorViewDelegate: AnyObject {
    func colorEditorDidFinish(_ view: ColorEditorView)
}

final class ColorEditorView: UIView {

    weak var delegate: ColorEditorViewDelegate?

    private static let presets = [0xFFFFFF, 0xF2C94C, 0xF2994A, 0xEB5757, 0xBB6BD9, 0x2F80ED, 0x27AE60, 0x333333]
    private static let systemKeys = 0xFFFFFF, systemPlate = 0xDFDFE5

    private let base: KeyboardTheme
    private var keys = SharedStore.themeKeyColor
    private var plate = SharedStore.plateColor
    private var editingKeys = true

    private let sampleRow = UIStackView()
    private var samples: [UILabel] = []
    private let segmented = UISegmentedControl(items: [SharedStore.localized("Keys"), SharedStore.localized("Background")])
    private let presetRow = UIStackView()
    private var presetButtons: [UIButton] = []
    private var sliderRows: [(label: UILabel, slider: UISlider)] = []
    private let resetButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)

    /// `base` is the system theme, before any colour of the user's.
    init(base: KeyboardTheme) {
        self.base = base
        super.init(frame: .zero)

        sampleRow.spacing = 5
        sampleRow.distribution = .fillEqually
        for letter in "qwerty" {
            let label = UILabel()
            label.text = String(letter)
            label.textAlignment = .center
            label.font = .systemFont(ofSize: 20)
            label.layer.cornerRadius = 6
            label.clipsToBounds = true
            samples.append(label)
            sampleRow.addArrangedSubview(label)
        }

        segmented.selectedSegmentIndex = 0
        segmented.addTarget(self, action: #selector(targetChanged), for: .valueChanged)

        presetRow.distribution = .equalSpacing
        for (index, preset) in Self.presets.enumerated() {
            let button = UIButton(type: .custom)
            button.tag = index
            button.backgroundColor = Self.color(preset)
            button.layer.cornerRadius = 14
            button.layer.borderWidth = 1
            button.layer.borderColor = UIColor.gray.withAlphaComponent(0.5).cgColor
            button.setImage(UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(weight: .bold)), for: .selected)
            button.tintColor = preset == 0xFFFFFF ? .black : .white
            button.addTarget(self, action: #selector(presetTapped(_:)), for: .touchUpInside)
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
            button.heightAnchor.constraint(equalToConstant: 28).isActive = true
            presetButtons.append(button)
            presetRow.addArrangedSubview(button)
        }

        let sliderStack = UIStackView()
        sliderStack.axis = .vertical
        sliderStack.spacing = 2
        for (index, name) in ["Red", "Green", "Blue"].enumerated() {
            let label = UILabel()
            label.text = SharedStore.localized(name)
            label.font = KeyboardFont.current.font(for: label.text ?? "", size: 14)
            label.widthAnchor.constraint(equalToConstant: 58).isActive = true
            let slider = UISlider()
            slider.minimumValue = 0
            slider.maximumValue = 255
            slider.tag = index
            slider.addTarget(self, action: #selector(sliderMoved(_:)), for: .valueChanged)
            sliderRows.append((label, slider))
            let row = UIStackView(arrangedSubviews: [label, slider])
            row.spacing = 8
            sliderStack.addArrangedSubview(row)
        }

        resetButton.setTitle(SharedStore.localized("Reset"), for: .normal)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        doneButton.setTitle(SharedStore.localized("Done"), for: .normal)
        doneButton.titleLabel?.font = KeyboardFont.current.font(for: doneButton.title(for: .normal) ?? "", size: 17, weight: .semibold)
        doneButton.accessibilityIdentifier = "colorEditorDone"
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [resetButton, UIView(), doneButton])

        let column = UIStackView(arrangedSubviews: [sampleRow, segmented, presetRow, sliderStack, buttons])
        column.axis = .vertical
        column.spacing = 6
        column.isLayoutMarginsRelativeArrangement = true
        column.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 6, trailing: 12)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            sampleRow.heightAnchor.constraint(equalToConstant: 36)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func color(_ rgb: Int) -> UIColor {
        UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }

    private var current: Int? { editingKeys ? keys : plate }
    private var shown: Int { current ?? (editingKeys ? Self.systemKeys : Self.systemPlate) }

    private func store(_ value: Int?) {
        if editingKeys { keys = value; SharedStore.themeKeyColor = value } else { plate = value; SharedStore.plateColor = value }
        refresh()
    }

    /// Repaint the panel in the colours chosen so far.
    private func refresh() {
        let theme = base.styled(keys: keys, plate: plate)
        backgroundColor = theme.plate
        for label in samples {
            label.backgroundColor = theme.keyBackground
            label.textColor = theme.keyText
        }
        segmented.overrideUserInterfaceStyle = base.isDark ? .dark : .light
        for (index, button) in presetButtons.enumerated() { button.isSelected = current == Self.presets[index] }
        for (index, row) in sliderRows.enumerated() {
            row.label.textColor = theme.textOnPlate
            let shift = 16 - 8 * index
            row.slider.value = Float((shown >> shift) & 0xFF)
        }
        resetButton.setTitleColor(theme.textOnPlate, for: .normal)
        doneButton.setTitleColor(theme.textOnPlate, for: .normal)
        resetButton.isHidden = keys == nil && plate == nil
    }

    @objc private func targetChanged() {
        editingKeys = segmented.selectedSegmentIndex == 0
        refresh()
    }

    @objc private func presetTapped(_ sender: UIButton) { store(Self.presets[sender.tag]) }

    @objc private func sliderMoved(_ slider: UISlider) {
        let shift = 16 - 8 * slider.tag
        store((shown & ~(0xFF << shift)) | Int(slider.value.rounded()) << shift)
    }

    @objc private func resetTapped() {
        keys = nil; plate = nil
        SharedStore.themeKeyColor = nil; SharedStore.plateColor = nil
        SharedStore.plateColor2 = nil; SharedStore.keyStyle = .solid
        refresh()
    }

    @objc private func doneTapped() { delegate?.colorEditorDidFinish(self) }
}
