import XCTest
import UIKit
import CoreText

final class KeyboardFontTests: XCTestCase {

    override func tearDown() {
        KeyboardFont.current = .system
        super.tearDown()
    }

    /// Khmer divination numerals U+17F0–17F9, which Battambang does not draw.
    private static let divinationNumerals = Set<UInt32>(0x17F0...0x17F9)

    private func glyphGaps(in font: UIFont, for scalars: [Unicode.Scalar]) -> Set<UInt32> {
        var gaps = Set<UInt32>()
        let ct = font as CTFont
        for scalar in scalars {
            var utf16 = Array(String(scalar).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
            let ok = CTFontGetGlyphsForCharacters(ct, &utf16, &glyphs, utf16.count)
            if !ok || glyphs.contains(0) { gaps.insert(scalar.value) }
        }
        return gaps
    }

    /// Every Khmer scalar the layouts actually put on a key.
    private var layoutKhmerScalars: [Unicode.Scalar] {
        var seen = Set<UInt32>()
        var out: [Unicode.Scalar] = []
        for language in [KeyboardLanguage.khmer, .english] {
            for page in [KeyboardPage.normal, .shift, .symbol, .symbolShift, .number] {
                for row in KeyboardLayouts.grid(language: language, page: page) {
                    for key in row {
                        for scalar in (key.label + (key.subLabel ?? "")).unicodeScalars
                        where scalar.isKhmer && !seen.contains(scalar.value) {
                            seen.insert(scalar.value)
                            out.append(scalar)
                        }
                    }
                }
            }
        }
        return out
    }

    // MARK: - Registration

    /// The classic failure here is a font that silently fails to register, or a
    /// mistyped PostScript name: both look exactly like "the setting does nothing".
    func testEveryBundledFaceResolves() {
        for font in KeyboardFont.allCases where font != .system {
            let resolved = font.font(for: "ក", size: 20)
            XCTAssertEqual(
                resolved.fontName, font.postScriptName,
                "\(font.rawValue) did not resolve to its bundled face"
            )
        }
    }

    // MARK: - Script routing

    func testLatinTextKeepsTheSystemFont() {
        for font in KeyboardFont.allCases {
            let resolved = font.font(for: "songsa", size: 20)
            XCTAssertEqual(
                resolved.fontName, UIFont.systemFont(ofSize: 20).fontName,
                "\(font.rawValue) must leave Latin text on the system font"
            )
        }
    }

    func testKhmerTextUsesTheSelectedFace() {
        for font in KeyboardFont.allCases where font != .system {
            XCTAssertEqual(font.font(for: "និង", size: 20).fontName, font.postScriptName)
        }
    }

    func testSystemSelectionNeverSubstitutes() {
        let system = UIFont.systemFont(ofSize: 20).fontName
        XCTAssertEqual(KeyboardFont.system.font(for: "និង", size: 20).fontName, system)
        XCTAssertEqual(KeyboardFont.system.font(for: "songsa", size: 20).fontName, system)
    }

    func testMixedStringCountsAsKhmer() {
        // A suggestion like "និង1" still needs the Khmer face for its Khmer run.
        XCTAssertEqual(KeyboardFont.googleSans.font(for: "និង1", size: 20).fontName,
                       KeyboardFont.googleSans.postScriptName)
    }

    // MARK: - Coverage

    /// Google Sans draws every Khmer glyph our layouts use.
    func testGoogleSansCoversEveryLayoutGlyph() {
        let font = KeyboardFont.googleSans.font(for: "ក", size: 20)
        XCTAssertEqual(glyphGaps(in: font, for: layoutKhmerScalars), [],
                       "Google Sans should cover the whole layout")
    }

    /// Battambang's only gaps are the divination numerals on the 2/2 symbol page,
    /// where CoreText falls back to the system face. Pinned so a future font
    /// swap cannot quietly widen the hole.
    func testBattambangGapsAreOnlyTheDivinationNumerals() {
        let font = KeyboardFont.battambang.font(for: "ក", size: 20)
        let gaps = glyphGaps(in: font, for: layoutKhmerScalars)
        XCTAssertTrue(gaps.isSubset(of: Self.divinationNumerals),
                      "unexpected Battambang gaps: " +
                      gaps.subtracting(Self.divinationNumerals)
                          .sorted().map { String(format: "U+%04X", $0) }.joined(separator: " "))
    }
}
