//
//  KeyboardLayouts.swift
//  AkkharaKit
//
//  The keyboard layouts, ported 1:1 from the Android resources:
//    res/xml/khmer_qwerty.xml, khmer_qwerty_shift.xml, khmer_symbol.xml,
//    khmer_symbol_shift.xml, qwerty.xml, qwerty_shift.xml, qwerty_symbol.xml,
//    qwerty_symbol_shift.xml, number.xml
//

#if canImport(UIKit)
import UIKit
#else
import Foundation
#endif

enum KeyboardLayouts {

    // MARK: - Convenience builders

    /// A character key whose inserted text equals its label, optionally with a
    /// long-press sub-label.
    private static func c(_ label: String, sub: String? = nil,
                          alt: [String] = [], w: CGFloat = 10) -> Key {
        Key(label: label, subLabel: sub, alternates: alt, action: .character(label), width: w)
    }

    /// A function (special) key.
    private static func fn(_ action: KeyAction,
                           label: String = "",
                           icon: String? = nil,
                           w: CGFloat = 10,
                           fontScale: CGFloat = 1.0) -> Key {
        Key(label: label, action: action, width: w, icon: icon, isSpecial: true, fontScale: fontScale)
    }

    // Shared function keys.
    private static var deleteKey: Key {
        Key(label: "", action: .backspace, width: 15, icon: "delete.left",
            isSpecial: true, isRepeatable: true)
    }

    private static var modeChangeKey: Key { fn(.modeChange, icon: "arrow.left.arrow.right", w: 11) }
    private static var emojiKey: Key { fn(.emoji, icon: Key.grinningFaceIcon, w: 11) }
    private static var returnKey: Key { fn(.enter, icon: "return", w: 18) }

    private static func spaceKey(_ language: KeyboardLanguage) -> Key {
        Key(label: language.spaceLabel, action: .space, width: 40, fontScale: 0.7)
    }

    // MARK: - Layout resolution

    static func grid(language: KeyboardLanguage, page: KeyboardPage) -> KeyboardGrid {
        switch page {
        case .number:
            return numberGrid(language)
        case .normal:
            return language == .khmer ? khmerAlphabet(shifted: false) : englishNormal
        case .shift:
            return language == .khmer ? khmerAlphabet(shifted: true) : englishShift
        case .symbol:
            return language == .khmer ? khmerSymbol(language) : englishSymbol
        case .symbolShift:
            return language == .khmer ? khmerSymbolShift(language) : englishSymbolShift
        }
    }

    // MARK: - Khmer: alphabet pages, built from the selected KhmerLayout

    /// The Khmer layout the alphabet pages are built from. The keyboard sets
    /// this from the user's choice in the container app.
    static var khmerLayout: KhmerLayout = .default

    /// SHIFT shows each key's shift character in place of its label.
    static func khmerAlphabet(_ layout: KhmerLayout = khmerLayout, shifted: Bool) -> KeyboardGrid {
        let side = layout.sideKeyWidth
        var grid: KeyboardGrid = layout.rows.indices.map { index in
            let w = index == layout.rows.count - 1 ? layout.lastRowKeyWidth : layout.keyWidth
            return layout.rows[index].map { spec in
                shifted ? c(spec.shift ?? spec.label, w: w)
                        : c(spec.label, sub: spec.shift, alt: spec.alternates ?? [], w: w)
            }
        }
        let last = grid.count - 1
        grid[last] = [fn(shifted ? .unshift : .shift, icon: shifted ? "shift.fill" : "shift", w: side)]
            + grid[last]
            + [Key(label: "", action: .backspace, width: side, icon: "delete.left",
                   isSpecial: true, isRepeatable: true)]
        let extras = layout.spaceBarKeys.map { spec in
            shifted ? c(spec.shift ?? spec.label, w: 9)
                    : c(spec.label, sub: spec.shift, alt: spec.alternates ?? [], w: 9)
        }
        var space = spaceKey(.khmer)
        space.width -= 9 * CGFloat(extras.count - 1)
        grid.append([fn(.symbols, label: "១២៣", w: 11, fontScale: 0.6), modeChangeKey, emojiKey, space]
                    + extras + [returnKey])
        return grid
    }

    // MARK: - Khmer: symbol (khmer_symbol.xml)

    private static func khmerSymbol(_ language: KeyboardLanguage) -> KeyboardGrid {
        [
            [c("១", sub: "1"), c("២", sub: "2"), c("៣", sub: "3"), c("៤", sub: "4"), c("៥", sub: "5"),
             c("៦", sub: "6"), c("៧", sub: "7"), c("៨", sub: "8"), c("៩", sub: "9"), c("០", sub: "0")],
            [c("+", sub: "~"), c("×", sub: "*"), c("÷", sub: "^"), c("=", sub: "("), c("៛", sub: ")"),
             c("ឪ", sub: "$"), c("ឱ", sub: "€"), c("ឧ", sub: "£"), c("ឩ", sub: "¥"), c("ឨ", sub: "៙")],
            [fn(.symbolsShift, label: "១/២", w: 15), c("៚"), c("ៜ"), c("៝"), c("៎"),
             c("ឝ"), c("ឞ"), c("ឳ"), deleteKey],
            [fn(.alphabet, label: "កខគ", w: 11, fontScale: 0.7), modeChangeKey, emojiKey,
             spaceKey(language), c("។", sub: "៕", alt: ["ៗ"], w: 9), returnKey]
        ]
    }

    // MARK: - Khmer: symbol shift (khmer_symbol_shift.xml)

    private static func khmerSymbolShift(_ language: KeyboardLanguage) -> KeyboardGrid {
        [
            [c("៱"), c("៲"), c("៳"), c("៴"), c("៵"), c("៶"), c("៷"), c("៸"), c("៹"), c("៰")],
            [c("/"), c("\\"), c("`"), c("´"), c("<"), c(">"), c("{"), c("}"), c("["), c("]")],
            [fn(.symbolsUnshift, label: "២/២", w: 15), c("_"), c("#"), c("&"), c("@"),
             c("%"), c("'"), c("\""), deleteKey],
            [fn(.alphabet, label: "កខគ", w: 11, fontScale: 0.7), modeChangeKey, emojiKey,
             spaceKey(language), c(",", w: 9), returnKey]
        ]
    }

    // MARK: - English: the iOS system keyboard
    //
    // Proportions measured off the iOS 26 iPhone keyboard: shift, delete and
    // the page keys are 1.25 letter keys wide with an extra gap before the
    // letters; the bottom row is 123 · emoji · space · return at
    // 1.25 / 1.25 / 5 / 2.5 letter keys, with a blank space bar and a return
    // icon. The language switch squeezes in after 123, taken from the space bar. Letters are drawn larger than the Khmer keys' default.

    /// A letter key at the iOS letter size.
    private static func l(_ label: String, alt: [String]? = nil, w: CGFloat = 10,
                          gap: CGFloat = 0) -> Key {
        Key(label: label, alternates: alt ?? latinSymbolAlternates[label] ?? [], action: .character(label), width: w,
            fontScale: 1.25, gapAfter: gap)
    }

    /// What iOS offers when a punctuation, currency or digit key is held, nearest
    /// the key first, plus the riel sign for Khmer users.
    static let latinSymbolAlternates: [String: [String]] = [
        "0": ["°"],
        "-": ["–", "—", "•"],
        "/": ["\\"],
        "&": ["§"],
        "$": ["€", "£", "¥", "₩", "₽", "៛"],
        "\"": ["»", "«", "”", "“", "„"],
        "'": ["’", "‘", "`"],
        ".": ["…", "·"],
        "?": ["¿"],
        "!": ["¡"],
        "%": ["‰"],
        "=": ["≠", "≈"],
        "+": ["±"],
        "<": ["≤", "«"],
        ">": ["≥", "»"]
    ]

    /// The accented letters iOS offers when a letter is held, in its order.
    static let latinAccents: [String: [String]] = [
        "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"],
        "c": ["ç", "ć", "č"],
        "e": ["é", "è", "ê", "ë", "ę", "ė", "ē"],
        "i": ["î", "ï", "í", "ī", "į", "ì"],
        "l": ["ł"],
        "n": ["ñ", "ń"],
        "o": ["ô", "ö", "ò", "ó", "œ", "ø", "ō", "õ"],
        "s": ["ß", "ś", "š"],
        "u": ["û", "ü", "ù", "ú", "ū"],
        "y": ["ÿ"],
        "z": ["ž", "ź", "ż"]
    ]

    /// `letter`'s accented forms, in the letter's case. ß has no single
    /// capital in common use, so SHIFT drops it rather than typing "SS".
    static func accents(for letter: String) -> [String] {
        let accents = latinAccents[letter.lowercased()] ?? []
        guard letter != letter.lowercased() else { return accents }
        return accents.map { $0.uppercased() }.filter { $0.count == 1 }
    }

    /// The Latin layout the alphabet pages are built from. The keyboard sets
    /// this from the user's choice in the container app.
    static var latinLayout: LatinLayout = .qwerty

    private static func englishLetters(shifted: Bool) -> KeyboardGrid {
        let rows = latinLayout.rows.map { row in
            row.map { shifted ? $0.uppercased() : String($0) }
        }
        func letter(_ label: String) -> Key {
            label == LatinLayout.deadKey ? l(label, alt: LatinLayout.deadKeyAlternates) : l(label, alt: accents(for: label))
        }
        let shift = fn(shifted ? .unshift : .shift, icon: shifted ? "shift.fill" : "shift", w: 12.5)
        let letterRows = rows.map { $0.map(letter) }
        let bottom = [englishBottomRow(page: fn(.symbols, label: "123", w: 11, fontScale: 0.9))]
        if latinLayout == .dvorak {
            // As iOS lays Dvorak out: delete ends the indented top row, and
            // the bottom row is shift and nine letters.
            var top = letterRows[0]
            top[0].gapBefore = 100 - 10 * CGFloat(top.count) - 15
            var narrowShift = shift
            narrowShift.width = 10
            return [top + [deleteKey], letterRows[1], [narrowShift] + letterRows[2]] + bottom
        }
        // Shift and delete keep their width; the letters sit centred between them.
        let gap = (100 - 25 - 10 * CGFloat(letterRows[2].count)) / 2
        var paddedShift = shift
        paddedShift.gapAfter = gap
        var last = letterRows[2]
        last[last.count - 1].gapAfter = gap
        return [letterRows[0], letterRows[1], [paddedShift] + last + [englishDeleteKey]] + bottom
    }

    private static var englishDeleteKey: Key {
        var key = deleteKey
        key.width = 12.5
        return key
    }

    /// iOS's bottom row, plus the language switch.
    private static func englishBottomRow(page: Key) -> KeyRow {
        [page, modeChangeKey, emojiKey,
         Key(label: KeyboardLanguage.english.spaceLabel, action: .space, width: 45, fontScale: 0.9),
         fn(.enter, icon: "return", w: 22)]
    }

    private static var englishNormal: KeyboardGrid { englishLetters(shifted: false) }
    private static var englishShift: KeyboardGrid { englishLetters(shifted: true) }

    /// iOS's third symbol row: a page key, five punctuation keys, delete.
    private static func englishSymbolRow3(_ page: Key) -> KeyRow {
        var page = page
        page.gapAfter = 2.5
        let marks = [".", ",", "?", "!", "'"].enumerated().map { i, mark in
            l(mark, w: 14, gap: i == 4 ? 2.5 : 0)
        }
        return [page] + marks + [englishDeleteKey]
    }

    // MARK: - English: symbol (iOS "123" page)

    private static var englishSymbol: KeyboardGrid {
        [
            // The Khmer digit is the sub-label: shown on the key, flicked down or held.
            zip("1234567890", "១២៣៤៥៦៧៨៩០").map { d, kh in
                var key = l(String(d))
                key.subLabel = String(kh)
                return key
            },
            ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""].map { l($0) },
            englishSymbolRow3(fn(.symbolsShift, label: "#+=", w: 12.5, fontScale: 0.9)),
            englishBottomRow(page: fn(.alphabet, label: "ABC", w: 11, fontScale: 0.9))
        ]
    }

    // MARK: - English: symbol shift (iOS "#+=" page)

    private static var englishSymbolShift: KeyboardGrid {
        [
            ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="].map { l($0) },
            ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"].map { l($0) },
            englishSymbolRow3(fn(.symbolsUnshift, label: "123", w: 12.5, fontScale: 0.9)),
            englishBottomRow(page: fn(.alphabet, label: "ABC", w: 11, fontScale: 0.9))
        ]
    }

    // MARK: - Number pad (number.xml, shared by both languages)

    private static func numberGrid(_ language: KeyboardLanguage) -> KeyboardGrid {
        [
            [c("+", w: 20), c("1", w: 20), c("2", w: 20), c("3", w: 20), c("%", w: 20)],
            [c("(", w: 20), c("4", w: 20), c("5", w: 20), c("6", w: 20),
             Key(label: "", action: .space, width: 20, icon: "space")],
            [c(")", w: 20), c("7", w: 20), c("8", w: 20), c("9", w: 20),
             Key(label: "", action: .backspace, width: 20, icon: "delete.left",
                 isSpecial: true, isRepeatable: true)],
            [fn(.alphabet, label: "ABC", w: 20, fontScale: 0.8),
             fn(.symbols, label: "?123", w: 20, fontScale: 0.7),
             c(",", w: 10), c("0", w: 20), c(".", w: 10), returnKey]
        ]
    }
}

/// The letter rows of the Latin keyboard, as iOS offers them.
enum LatinLayout: String, CaseIterable {
    case azertyFrench, azerty, qwertyFrench, qwerty, qwertz, dvorak

    var name: String {
        switch self {
        case .azertyFrench: return "AZERTY – Français"
        case .azerty: return "AZERTY"
        case .qwertyFrench: return "QWERTY – Français"
        case .qwerty: return "QWERTY"
        case .qwertz: return "QWERTZ"
        case .dvorak: return "Dvorak"
        }
    }

    /// The French layouts' accent key: it types ´, then merges into the
    /// next letter when that letter takes it (´ e → é), like iOS.
    static let deadKey = "´"
    static let deadKeyAlternates = ["¨", "^", "`"]

    /// Three rows of letters, without shift or delete.
    var rows: [String] {
        switch self {
        case .azertyFrench: return ["azertyuiop", "qsdfghjklm", "wxcvbn´"]
        case .azerty: return ["azertyuiop", "qsdfghjklm", "wxcvbn"]
        case .qwertyFrench: return ["qwertyuiop", "asdfghjkl´", "zxcvbnm"]
        case .qwerty: return ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        case .qwertz: return ["qwertzuiop", "asdfghjkl", "yxcvbnm"]
        case .dvorak: return ["pyfgcrl", "aoeuidhtns", "qjkxbmwvz"]
        }
    }
}
