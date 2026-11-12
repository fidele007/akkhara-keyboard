import XCTest

/// The NiDA Khmer layout, per docs/superpowers/specs/2026-09-12-akkhara-keyboard-design.md §5.
final class KeyboardLayoutTests: XCTestCase {

    private static let nidaNormal = [
        ["ឆ", "ឹ", "េ", "រ", "ត", "យ", "ុ", "ិ", "ោ", "ផ"],
        ["ា", "ស", "ដ", "ថ", "ង", "ហ", "្", "ក", "ល", "់"],
        ["ឋ", "ខ", "ច", "វ", "ប", "ន", "ម", "ើ"],
    ]

    private static let nidaShift = [
        ["ឈ", "ឺ", "ែ", "ឬ", "ទ", "ួ", "ូ", "ី", "ៅ", "ភ"],
        ["ាំ", "ៃ", "ឌ", "ធ", "អ", "ះ", "ញ", "គ", "ឡ", "៉"],
        ["ឍ", "ឃ", "ជ", "េះ", "ព", "ណ", "ំ", "ោះ"],
    ]

    /// Character (non-function) keys in one row.
    private func characterKeys(_ grid: KeyboardGrid, row: Int) -> [Key] {
        grid[row].filter { !$0.isSpecial }
    }

    private func labels(_ grid: KeyboardGrid, row: Int) -> [String] {
        characterKeys(grid, row: row).map(\.label)
    }

    // MARK: - Content

    func testKhmerNormalRowsMatchNiDA() {
        let grid = KeyboardLayouts.grid(language: .khmer, page: .normal)
        for (row, expected) in Self.nidaNormal.enumerated() {
            XCTAssertEqual(labels(grid, row: row), expected, "unshifted row \(row)")
        }
    }

    func testKhmerShiftRowsMatchNiDA() {
        let grid = KeyboardLayouts.grid(language: .khmer, page: .shift)
        for (row, expected) in Self.nidaShift.enumerated() {
            XCTAssertEqual(labels(grid, row: row), expected, "shifted row \(row)")
        }
    }

    // MARK: - Invariants

    /// A row summing over 100 overflows the keyboard bounds: KeyboardView treats
    /// Key.width as a percentage of 100 and clamps its centring margin at zero.
    func testEveryRowFitsWithinTheKeyboardWidth() {
        for language in [KeyboardLanguage.khmer, .english] {
            for page in [KeyboardPage.normal, .shift, .symbol, .symbolShift, .number] {
                let grid = KeyboardLayouts.grid(language: language, page: page)
                for (index, row) in grid.enumerated() {
                    let total = row.reduce(CGFloat(0)) { $0 + $1.width }
                    XCTAssertLessThanOrEqual(
                        total, 100,
                        "\(language)/\(page) row \(index) sums to \(total)"
                    )
                }
            }
        }
    }

    /// Long-press on an unshifted key must insert exactly what the shift page
    /// produces at the same position, or the two pages disagree about the layout.
    func testEveryUnshiftedKeyLongPressesToItsShiftCounterpart() {
        let normal = KeyboardLayouts.grid(language: .khmer, page: .normal)
        let shifted = KeyboardLayouts.grid(language: .khmer, page: .shift)

        for row in 0..<Self.nidaNormal.count {
            let normalKeys = characterKeys(normal, row: row)
            let shiftLabels = labels(shifted, row: row)
            XCTAssertEqual(normalKeys.count, shiftLabels.count, "row \(row) key counts differ")

            for (index, key) in normalKeys.enumerated() where index < shiftLabels.count {
                XCTAssertEqual(
                    key.subLabel, shiftLabels[index],
                    "row \(row) key \(index) (\(key.label)) sub-label"
                )
            }
        }
    }

    func testKhmerAlphabetPunctuationKeyMatchesShiftPage() {
        let normal = KeyboardLayouts.grid(language: .khmer, page: .normal)
        let shifted = KeyboardLayouts.grid(language: .khmer, page: .shift)
        let row = normal.count - 1
        let normalPunctuation = characterKeys(normal, row: row).last
        let shiftedPunctuation = characterKeys(shifted, row: row).last

        XCTAssertEqual(normalPunctuation?.label, "។")
        XCTAssertEqual(normalPunctuation?.subLabel, "?")
        XCTAssertEqual(normalPunctuation?.alternates, ["៕", "ៗ"])
        XCTAssertEqual(shiftedPunctuation?.label, "?")
    }

    // MARK: - Selectable layouts

    /// Every built-in layout validates, fills rows 1–3 to exactly 100, and
    /// keeps the long-press / shift-page agreement.
    func testBuiltInLayoutsProduceFullWidthConsistentPages() {
        defer { KeyboardLayouts.khmerLayout = .default }
        for layout in KhmerLayout.builtIns {
            XCTAssertNoThrow(try layout.validate(), layout.name)
            KeyboardLayouts.khmerLayout = layout
            let normal = KeyboardLayouts.grid(language: .khmer, page: .normal)
            let shifted = KeyboardLayouts.grid(language: .khmer, page: .shift)
            XCTAssertEqual(normal.count, layout.rows.count + 1, layout.name)
            for row in layout.rows.indices {
                let total = normal[row].reduce(CGFloat(0)) { $0 + $1.width }
                XCTAssertEqual(total, 100, accuracy: 0.001, "\(layout.name) row \(row)")
                XCTAssertEqual(characterKeys(normal, row: row).map(\.subLabel),
                               labels(shifted, row: row), "\(layout.name) row \(row)")
            }
        }
    }

    func testLatinLayoutsMatchIOS() {
        defer { KeyboardLayouts.latinLayout = .qwerty }
        func rows(_ layout: LatinLayout) -> [String] {
            KeyboardLayouts.latinLayout = layout
            return KeyboardLayouts.grid(language: .english, page: .normal).prefix(3).map { row in
                row.map { $0.isSpecial || $0.action == .backspace ? "|" : $0.label }.joined()
            }
        }
        XCTAssertEqual(rows(.azertyFrench), ["azertyuiop", "qsdfghjklm", "|wxcvbn´|"])
        XCTAssertEqual(rows(.azerty), ["azertyuiop", "qsdfghjklm", "|wxcvbn|"])
        XCTAssertEqual(rows(.qwertyFrench), ["qwertyuiop", "asdfghjkl´", "|zxcvbnm|"])
        XCTAssertEqual(rows(.qwertz), ["qwertzuiop", "asdfghjkl", "|yxcvbnm|"])
        XCTAssertEqual(rows(.dvorak), ["pyfgcrl|", "aoeuidhtns", "|qjkxbmwvz"])
        // Every row but the centred nine-letter ones spans the keyboard.
        for layout in LatinLayout.allCases {
            KeyboardLayouts.latinLayout = layout
            for row in KeyboardLayouts.grid(language: .english, page: .normal).prefix(3) where row.count != 9 {
                XCTAssertEqual(row.reduce(0) { $0 + $1.gapBefore + $1.width + $1.gapAfter }, 100, accuracy: 0.01, layout.name)
            }
        }
        KeyboardLayouts.latinLayout = .azertyFrench
        let accent = KeyboardLayouts.grid(language: .english, page: .normal)[2].first { $0.label == "´" }
        XCTAssertEqual(accent?.alternates, ["¨", "^", "`"])
    }

    func testNiDALayoutsComeWithAndWithoutADigitRow() {
        XCTAssertEqual(KhmerLayout.builtIns.map(\.name),
                       ["Apple", "Gboard", "Khmer Smart Keyboard", "Khmerism", "Khmerlang", "NiDA", "NiDA + digits", "NiDA (11 columns)", "NiDA (11 columns) + digits"])
        for layout in [KhmerLayout.nida, .nida11] {
            let digits = KhmerLayout.builtIns.first { $0.name == layout.name + " + digits" }
            XCTAssertEqual(digits?.rows.dropFirst().map { $0 }, layout.rows, layout.name)
            XCTAssertEqual(digits?.rows.first?.prefix(10).map { $0 }, KhmerLayout.digitRow, layout.name)
        }
        XCTAssertEqual(KhmerLayout.digitRow.map(\.label).joined(), "១២៣៤៥៦៧៨៩០")
        XCTAssertEqual(KhmerLayout.digitRow.map(\.shift), ["!", "ៗ", "\"", "៛", "%", "៍", "័", "៏", "(", ")"])
        XCTAssertEqual(KhmerLayout.digitRow.flatMap { $0.alternates ?? [] }.joined(), "1234567890")
    }

    func testEnglishNumberRowShowsKhmerDigits() {
        let row = KeyboardLayouts.grid(language: .english, page: .symbol)[0]
        XCTAssertEqual(row.compactMap(\.subLabel).joined(), "១២៣៤៥៦៧៨៩០")
    }

    /// Digit keys are not swipe keys, so adding the row must leave every
    /// character decoding to the same key index.
    func testDigitRowLeavesSwipeKeysUnchanged() {
        defer { KeyboardLayouts.khmerLayout = .default }
        let plain = SwipeLexicon(grid: KeyboardLayouts.grid(language: .khmer, page: .normal))
        KeyboardLayouts.khmerLayout = KhmerLayout.nida.withDigitRow
        let withDigits = SwipeLexicon(grid: KeyboardLayouts.grid(language: .khmer, page: .normal))
        XCTAssertEqual(withDigits.charToKey, plain.charToKey)
    }

    func testElevenColumnLayoutHasElevenKeysInTheTopRows() {
        XCTAssertEqual(KhmerLayout.nida11.rows.map(\.count), [11, 11, 9])
        XCTAssertEqual(KhmerLayout.nida11.keyWidth, 100 / 11, accuracy: 0.001)
    }

    func testKhmerismLayoutKeepsItsKeyOrder() throws {
        let layout = KhmerLayout.khmerism
        try layout.validate()
        let keys = layout.rows.flatMap { $0 }
        XCTAssertEqual(layout.rows.map(\.count), [11, 11, 11, 9])
        XCTAssertEqual(layout.keyWidth, 100 / 11, accuracy: 0.001)
        XCTAssertEqual(layout.sideKeyWidth, layout.keyWidth, accuracy: 0.001)
        XCTAssertEqual(keys[5].label, "៉")           // the diacritic key
        XCTAssertEqual(keys[5].shift, "៊")
        // ំ ់ replace ។ beside the space bar; the row still fills the width.
        let bottom = KeyboardLayouts.khmerAlphabet(layout, shifted: false).last!
        XCTAssertEqual(bottom.compactMap { if case .character(let c) = $0.action { return c } else { return nil } }, ["ំ", "់"])
        XCTAssertEqual(bottom.map(\.width).reduce(0, +), 100, accuracy: 0.001)
        let shifted = KeyboardLayouts.khmerAlphabet(layout, shifted: true).last!
        XCTAssertEqual(shifted.compactMap { if case .character(let c) = $0.action { return c } else { return nil } }, ["។", "?"])
    }

    func testAppleLayoutMatchesTheSystemKeyboard() {
        let layout = KhmerLayout.apple
        XCTAssertEqual(layout.rows.map(\.count), [12, 12, 12, 10])
        XCTAssertEqual(layout.rows.map { $0.map(\.label).joined() },
                       ["១២៣៤៥៦៧៨៩០ឥឲ", "ឆឹេរតយុិោផៀឪ", "ាសដថងហ្កលើ់ឭ", "ឋខចវបនមឦ។៊"])
        // Nothing beside the space bar; it takes the room and the row still fills the width.
        let bottom = KeyboardLayouts.khmerAlphabet(layout, shifted: false).last!
        XCTAssertFalse(bottom.contains { if case .character = $0.action { return true } else { return false } })
        XCTAssertEqual(bottom.map(\.width).reduce(0, +), 100, accuracy: 0.001)
    }

    func testSmartLayoutMatchesTheKhmerSmartKeyboard() throws {
        let layout = KhmerLayout.smart
        try layout.validate()
        XCTAssertEqual(layout.rows.map { $0.map(\.label).joined() },
                       ["១២៣៤៥៦៧៨៩០", "ឆឹេរតយុិោផ", "ាសដថងហ្កល់", "ឋខចវបនមុំៀើ"])
        XCTAssertEqual(layout.rows.map { $0.compactMap(\.shift).joined() },
                       ["!ៗឯ៛%៍័៏៌៊", "ឈឺែឬទួូីៅភ", "ាំៃឌធអះញគឡ៉", "ឍឃជេះពណំុះឿោះ"])
        // Ten keys plus shift and delete: the last row's keys narrow, the rows above stay at 10.
        XCTAssertEqual(layout.keyWidth, 10, accuracy: 0.001)
        XCTAssertEqual(layout.lastRowKeyWidth, 100 / 12, accuracy: 0.001)
        XCTAssertEqual(layout.sideKeyWidth, 100 / 12, accuracy: 0.001)
    }

    /// A layout naming no space-bar keys gets ។, which the editor shows and saves back as nil.
    func testDefaultSpaceBarKey() {
        let bottom = KeyboardLayouts.khmerAlphabet(.nida, shifted: false).last!
        let full = bottom.first { $0.action == .character("។") }
        XCTAssertEqual(full?.subLabel, "?")
        XCTAssertEqual(full?.alternates, ["៕", "ៗ"])
        XCTAssertEqual(KhmerLayout.nida.spaceBarKeys, KhmerLayout.defaultBottomKeys)
        XCTAssertEqual(KhmerLayout.apple.spaceBarKeys, [])
    }

    /// A key with no shift character shows its own label on the SHIFT page.
    func testCustomLayoutWithoutShiftCharacters() {
        defer { KeyboardLayouts.khmerLayout = .default }
        KeyboardLayouts.khmerLayout = KhmerLayout(name: "Mini", rows: [
            [.init(label: "ក")], [.init(label: "ខ", shift: "ឃ")], [.init(label: "គ")],
        ])
        let shifted = KeyboardLayouts.grid(language: .khmer, page: .shift)
        XCTAssertEqual(labels(shifted, row: 0), ["ក"])
        XCTAssertEqual(labels(shifted, row: 1), ["ឃ"])
        XCTAssertLessThanOrEqual(shifted[2].reduce(CGFloat(0)) { $0 + $1.width }, 100)
    }

    func testLayoutJSONRoundTrips() throws {
        for layout in KhmerLayout.builtIns {
            XCTAssertEqual(try KhmerLayout.decode(layout.encoded()), layout)
        }
    }

    func testImportRejectsUnusableLayouts() {
        func decode(_ json: String) throws -> KhmerLayout { try KhmerLayout.decode(Data(json.utf8)) }
        XCTAssertThrowsError(try decode("not json"))
        XCTAssertThrowsError(try decode(#"{"name":"X","rows":[[{"label":"ក"}]]}"#)) {
            XCTAssertEqual($0 as? KhmerLayout.ValidationError, .wrongRowCount)
        }
        XCTAssertThrowsError(try decode(#"{"name":"X","rows":[[{"label":"ក"}],[],[{"label":"ខ"}]]}"#)) {
            XCTAssertEqual($0 as? KhmerLayout.ValidationError, .badRow(1))
        }
        XCTAssertThrowsError(try decode(#"{"name":"X","rows":[[{"label":""}],[{"label":"ក"}],[{"label":"ខ"}]]}"#)) {
            XCTAssertEqual($0 as? KhmerLayout.ValidationError, .emptyKey(row: 0))
        }
        XCTAssertThrowsError(try decode(#"{"name":" ","rows":[[{"label":"ក"}],[{"label":"ក"}],[{"label":"ខ"}]]}"#)) {
            XCTAssertEqual($0 as? KhmerLayout.ValidationError, .emptyName)
        }
        let minimal = #"{"name":"X","rows":[[{"label":"ក"}],[{"label":"ក"}],[{"label":"ខ"}]]}"#
        XCTAssertNoThrow(try decode(minimal), "shift and alternates are optional")
    }

    // MARK: - Flick gesture

    /// A vertical flick inserts the sub-label; a tap or a sideways slide across
    /// the row must not.
    func testFlickRecognisesDeliberateVerticalDragsOnly() {
        let height: CGFloat = 58   // a portrait key row

        XCTAssertTrue(Key.isFlick(dx: 0, dy: 30, keyHeight: height), "flick down")
        XCTAssertTrue(Key.isFlick(dx: 0, dy: -30, keyHeight: height), "flick up")
        XCTAssertTrue(Key.isFlick(dx: -8, dy: 28, keyHeight: height), "slightly skewed flick")

        XCTAssertFalse(Key.isFlick(dx: 0, dy: 0, keyHeight: height), "a plain tap")
        XCTAssertFalse(Key.isFlick(dx: 2, dy: 6, keyHeight: height), "finger wobble")
        XCTAssertFalse(Key.isFlick(dx: 60, dy: 25, keyHeight: height), "sideways slide")
        // Short keys still need a real gesture, not a few pixels.
        XCTAssertFalse(Key.isFlick(dx: 0, dy: 10, keyHeight: 20), "tiny key, tiny drag")
    }

    func testFlickUpTypesAConsonantsSubscript() {
        let ka = Key(label: "ក", subLabel: "គ", action: .character("ក"))
        XCTAssertEqual(ka.flickText(downward: false, subscripts: true), "\u{17D2}ក")
        XCTAssertEqual(ka.flickText(downward: true, subscripts: true), "គ", "down types the SHIFT character")
        XCTAssertEqual(ka.flickText(downward: false, subscripts: false), "គ", "setting off")

        // Vowels and signs have no subscript; both directions type the sub-label.
        let aa = Key(label: "ា", subLabel: "ាំ", action: .character("ា"))
        XCTAssertEqual(aa.flickText(downward: false, subscripts: true), "ាំ")
        // A consonant without a sub-label still flicks up to its subscript.
        let bare = Key(label: "ល", action: .character("ល"))
        XCTAssertEqual(bare.flickText(downward: false, subscripts: true), "\u{17D2}ល")
        XCTAssertNil(bare.flickText(downward: true, subscripts: true))
    }

    // MARK: - Neighbouring keys

    private func neighbours(_ layout: KhmerLayout, _ key: Character) -> Set<Character> {
        Set((layout.neighbours[key.unicodeScalars.first!] ?? []).map(Character.init))
    }

    /// NiDA's ក: ្ and ល beside it, ុ ិ ោ above, ន ម ើ below (the last row
    /// sits one key in), and គ on its shift page. compare_khmer_autocorrect.py
    /// computes the same.
    func testNeighboursFollowTheLayout() {
        XCTAssertEqual(neighbours(.nida, "ក"), ["្", "ល", "ុ", "ិ", "ោ", "ន", "ម", "ើ", "គ"])
        XCTAssertEqual(neighbours(.nida, "ត"), ["រ", "យ", "ថ", "ង", "ហ", "ទ"])
        XCTAssertNotEqual(neighbours(.khmerlang, "ក"), neighbours(.nida, "ក"))
    }

    func testTypoDistanceUsesTheGivenLayout() {
        // ោ sits above and right of ក on NiDA; on Khmerlang it's a shift
        // character elsewhere.
        let ka = Array("ក".unicodeScalars), oo = Array("ោ".unicodeScalars)
        XCTAssertEqual(Levenshtein.distance(ka, oo, table: Levenshtein.table(khmerLayout: .nida)), 1)
        XCTAssertEqual(Levenshtein.distance(ka, oo, table: Levenshtein.table(khmerLayout: .khmerlang)), 2)
    }

    /// The tablet pages move function keys and add , and .; swipe must still
    /// read the same letters in the same order, and every row must fit.
    func testTabletKeepsSwipeKeysAndFits() {
        defer { KeyboardLayouts.isTablet = false; KeyboardLayouts.isSplit = false }
        for language in [KeyboardLanguage.english, .khmer] {
            for split in [false, true] {
                let phone = KeyboardLayouts.grid(language: language, page: .normal)
                KeyboardLayouts.isTablet = true
                KeyboardLayouts.isSplit = split
                let tablet = KeyboardLayouts.grid(language: language, page: .normal)
                KeyboardLayouts.isTablet = false
                XCTAssertEqual(SwipeLexicon.characterKeys(in: tablet).map(\.label),
                               SwipeLexicon.characterKeys(in: phone).map(\.label))
                for row in tablet {
                    XCTAssertLessThanOrEqual(row.reduce(0) { $0 + $1.gapBefore + $1.width + $1.gapAfter }, 100.01)
                }
                if language == .english {
                    XCTAssertTrue(tablet.joined().contains { $0.label == "," && $0.subLabel == "!" })
                    XCTAssertEqual(tablet[0].first?.subLabel, "1")
                }
            }
        }
    }
}
