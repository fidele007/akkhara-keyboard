import XCTest

/// The NiDA Khmer layout, per docs/superpowers/specs/2026-09-12-akkhara-keyboard-design.md §5.
final class KeyboardLayoutTests: XCTestCase {

    private static let nidaNormal = [
        ["១", "២", "៣", "៤", "៥", "៦", "៧", "៨", "៩", "០"],
        ["ឆ", "ឹ", "េ", "រ", "ត", "យ", "ុ", "ិ", "ោ", "ផ"],
        ["ា", "ស", "ដ", "ថ", "ង", "ហ", "្", "ក", "ល", "ើ"],
        ["ឋ", "ខ", "ច", "វ", "ប", "ន", "ម", "់"],
    ]

    private static let nidaShift = [
        ["!", "ៗ", "\"", "៛", "%", "៍", "័", "៏", "(", ")"],
        ["ឈ", "ឺ", "ែ", "ឬ", "ទ", "ួ", "ូ", "ី", "ៅ", "ភ"],
        ["ាំ", "ៃ", "ឌ", "ធ", "អ", "ះ", "ញ", "គ", "ឡ", "ោះ"],
        ["ឍ", "ឃ", "ជ", "េះ", "ព", "ណ", "ំ", "៉"],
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
}
