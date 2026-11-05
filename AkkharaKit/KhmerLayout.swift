//
//  KhmerLayout.swift
//  AkkharaKit
//
//  The character keys of the Khmer alphabet page, as data: the three built-in
//  layouts plus any the user makes, imports or exports as JSON. Function keys
//  (shift, delete, the bottom row) stay fixed in KeyboardLayouts, so a layout
//  can never lose a way to type, delete or switch keyboards.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

struct KhmerLayout: Codable, Equatable, Identifiable {

    struct KeySpec: Codable, Equatable {
        /// Inserted on tap.
        var label: String
        /// The SHIFT-page character, also typed by flick and long-press.
        /// Nil shows the label itself on the SHIFT page.
        var shift: String?
        /// Further characters in the hold popup, after `shift`.
        var alternates: [String]?
    }

    /// Unique among layouts; the selection is stored by name.
    var name: String
    /// Three rows, or four with a digit row on top. The last row sits
    /// between shift and delete.
    var rows: [[KeySpec]]
    /// Keys between space and return in place of ។, at most two. Nil keeps ។.
    var bottomKeys: [KeySpec]?

    var id: String { name }

    static let maxKeysPerRow = 12

    /// Why a layout (typically an imported file) cannot be used.
    enum ValidationError: LocalizedError, Equatable {
        case emptyName
        case wrongRowCount
        case badRow(Int)
        case emptyKey(row: Int)
        case tooManyBottomKeys

        var errorDescription: String? {
            switch self {
            case .emptyName:
                return String(localized: "The layout needs a name.")
            case .wrongRowCount:
                return String(localized: "A layout must have 3 rows, or 4 with a digit row.")
            case .badRow(let row):
                return String(localized: "Row \(row + 1) must have 1 to \(KhmerLayout.maxKeysPerRow) keys, or 2 fewer on the last row.")
            case .emptyKey(let row):
                return String(localized: "Row \(row + 1) has a key without a character.")
            case .tooManyBottomKeys:
                return String(localized: "Only 2 keys fit beside the space bar.")
            }
        }
    }

    func validate() throws {
        guard !name.allSatisfy(\.isWhitespace) else { throw ValidationError.emptyName }
        guard (3...4).contains(rows.count) else { throw ValidationError.wrongRowCount }
        for (index, row) in rows.enumerated() {
            let limit = index == rows.count - 1 ? Self.maxKeysPerRow - 2 : Self.maxKeysPerRow
            guard (1...limit).contains(row.count) else { throw ValidationError.badRow(index) }
            guard row.allSatisfy({ !$0.label.isEmpty }) else { throw ValidationError.emptyKey(row: index) }
        }
        guard (bottomKeys?.count ?? 0) <= 2 else { throw ValidationError.tooManyBottomKeys }
        guard bottomKeys?.allSatisfy({ !$0.label.isEmpty }) ?? true else { throw ValidationError.emptyKey(row: rows.count) }
    }

    // MARK: - JSON

    static func decode(_ data: Data) throws -> KhmerLayout {
        let layout = try JSONDecoder().decode(KhmerLayout.self, from: data)
        try layout.validate()
        return layout
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    // MARK: - Geometry

    /// Width of one character key, as a percentage of the row. The widest row
    /// above the last sets it.
    var keyWidth: CGFloat {
        let columns = max(rows.dropLast().map(\.count).max() ?? 10, 1)
        return 100 / CGFloat(columns)
    }

    /// The last row's character keys: narrower than the rest when its keys plus
    /// shift and delete outnumber the widest row, so the rows above stay full.
    var lastRowKeyWidth: CGFloat {
        min(keyWidth, 100 / CGFloat((rows.last?.count ?? 8) + 2))
    }

    /// Shift and delete share whatever the last row's characters leave, but are
    /// never narrower than one of its character keys.
    var sideKeyWidth: CGFloat {
        max(lastRowKeyWidth, (100 - CGFloat(rows.last?.count ?? 0) * lastRowKeyWidth) / 2)
    }

    /// Characters one slip apart on this layout: keys that touch on the same
    /// page (beside, above, below and diagonally, rows centred as
    /// KeyboardView lays them out), and a key's label and shift character (a
    /// missed or stray shift: ក / គ, ិ / ី on NiDA). Single scalars only.
    /// Mirrored by compare_khmer_autocorrect.layout_neighbours.
    var neighbours: [Unicode.Scalar: Set<Unicode.Scalar>] {
        var keys: [(row: Int, x: CGFloat, label: String, shift: String)] = []
        for (r, row) in rows.enumerated() {
            let width = r == rows.count - 1 ? lastRowKeyWidth : keyWidth
            let start = (100 - CGFloat(row.count) * width) / 2
            for (j, spec) in row.enumerated() {
                keys.append((r, start + (CGFloat(j) + 0.5) * width, spec.label, spec.shift ?? spec.label))
            }
        }
        var table: [Unicode.Scalar: Set<Unicode.Scalar>] = [:]
        func pair(_ a: String, _ b: String) {
            guard a != b, a.unicodeScalars.count == 1, b.unicodeScalars.count == 1,
                  let x = a.unicodeScalars.first, let y = b.unicodeScalars.first else { return }
            table[x, default: []].insert(y)
            table[y, default: []].insert(x)
        }
        for (i, a) in keys.enumerated() {
            pair(a.label, a.shift)
            for b in keys[(i + 1)...] where abs(a.row - b.row) <= 1 && abs(a.x - b.x) <= keyWidth * 1.01 {
                pair(a.label, b.label)
                pair(a.shift, b.shift)
            }
        }
        return table
    }
}

// MARK: - Built-in layouts

extension KhmerLayout {

    private static func k(_ label: String, _ shift: String? = nil, _ alternates: [String]? = nil) -> KeySpec {
        KeySpec(label: label, shift: shift, alternates: alternates)
    }

    /// Alphabetical, each NiDA layout followed by its digit-row version.
    static let builtIns: [KhmerLayout] = [apple, gboard, smart, khmerism, khmerlang, nida, nida.withDigitRow, nida11, nida11.withDigitRow]

    var hasDigitRow: Bool { rows.count == 4 }

    /// What sits beside the space bar when a layout names nothing: ។.
    static let defaultBottomKeys: [KeySpec] = [k("។", "?", ["៕", "ៗ"])]

    var spaceBarKeys: [KeySpec] { bottomKeys ?? Self.defaultBottomKeys }

    /// NiDA's number row: Khmer digits, NiDA's shifted signs on shift (and
    /// flick), the Latin digit in the hold popup. Swipe skips digit keys
    /// entirely (see SwipeLexicon.isCharacterKey), so ៍ ័ ៏ still decode to
    /// the ់ key.
    static let digitRow: [KeySpec] = [
        k("១", "!", ["1"]), k("២", "ៗ", ["2"]), k("៣", "\"", ["3"]), k("៤", "៛", ["4"]),
        k("៥", "%", ["5"]), k("៦", "៍", ["6"]), k("៧", "័", ["7"]), k("៨", "៏", ["8"]),
        k("៩", "(", ["9"]), k("០", ")", ["0"]),
    ]

    /// The same layout with the digit row on top. Not localized: the name is
    /// how the selection is stored, and the extension has no string catalog.
    /// Wider layouts get NiDA's next number-row key, ឥ / ៌.
    var withDigitRow: KhmerLayout {
        let columns = rows.map(\.count).max() ?? 10
        let digits = Self.digitRow + (columns > 10 ? [Self.k("ឥ", "៌", ["ឲ"])] : [])
        return KhmerLayout(name: "\(name) + digits", rows: [digits] + rows)
    }

    static var `default`: KhmerLayout { nida }

    /// The phone NiDA layout Akkhara ships with: 10 columns, the NiDA
    /// characters that lost their key reachable by holding a neighbour.
    static let nida = KhmerLayout(name: "NiDA", rows: [
        [k("ឆ", "ឈ"), k("ឹ", "ឺ"), k("េ", "ែ", ["ឯ"]), k("រ", "ឬ", ["ឫ"]),
         k("ត", "ទ"), k("យ", "ួ"), k("ុ", "ូ", ["ុំ", "ុះ"]), k("ិ", "ី", ["ឦ"]),
         k("ោ", "ៅ", ["ោះ", "ឱ"]), k("ផ", "ភ", ["ៀ", "ឿ", "ឩ", "ឪ", "ឧ", "ឳ", "ឰ"])],
        [k("ា", "ាំ"), k("ស", "ៃ"), k("ដ", "ឌ"), k("ថ", "ធ"),
         k("ង", "អ", ["ឥ", "ឲ"]), k("ហ", "ះ"), k("្", "ញ"), k("ក", "គ"),
         k("ល", "ឡ", ["៖"]), k("់", "៉", ["៊", "ៈ", "៍", "័", "៌", "៏", "៎"])],
        [k("ឋ", "ឍ", ["ឮ", "ឭ"]), k("ខ", "ឃ"), k("ច", "ជ"), k("វ", "េះ"),
         k("ប", "ព"), k("ន", "ណ"), k("ម", "ំ"), k("ើ", "ោះ")],
    ])

    /// NiDA closer to the desktop layout: the ៀ, ់ and ុំ / ៊ keys get columns
    /// of their own, at the cost of narrower keys.
    static let nida11 = KhmerLayout(name: "NiDA (11 columns)", rows: [
        [k("ឆ", "ឈ"), k("ឹ", "ឺ"), k("េ", "ែ", ["ឯ"]), k("រ", "ឬ", ["ឫ"]),
         k("ត", "ទ"), k("យ", "ួ"), k("ុ", "ូ"), k("ិ", "ី", ["ឦ"]),
         k("ោ", "ៅ", ["ោះ", "ឱ"]), k("ផ", "ភ", ["ឩ", "ឪ", "ឧ", "ឳ", "ឰ"]), k("ៀ", "ឿ")],
        [k("ា", "ាំ"), k("ស", "ៃ"), k("ដ", "ឌ"), k("ថ", "ធ"),
         k("ង", "អ", ["ឥ", "ឲ"]), k("ហ", "ះ"), k("្", "ញ"), k("ក", "គ"),
         k("ល", "ឡ", ["៖"]), k("ើ", "ោះ"), k("់", "៉", ["៍", "័", "៌", "៏", "៎"])],
        [k("ឋ", "ឍ", ["ឮ", "ឭ"]), k("ខ", "ឃ"), k("ច", "ជ"), k("វ", "េះ"),
         k("ប", "ព"), k("ន", "ណ"), k("ម", "ំ"), k("ុំ", "ុះ"), k("៊", "ៈ")],
    ])

    /// The original Khmerlang keyboard (Android khmer_qwerty.xml). Its SHIFT
    /// page becomes each key's shift character; its long-press characters
    /// move to the hold popup.
    static let khmerlang = KhmerLayout(name: "Khmerlang", rows: [
        [k("ំ", "ឈ", ["៌"]), k("េ", "ឆ", ["ោះ"]), k("ែ", "ឹ", ["ឯ"]), k("រ", "ឺ", ["ឫ"]),
         k("ត", "ួ", ["ឥ"]), k("យ", "ូ", ["ឧ"]), k("ុ", "ោ", ["ុំ"]), k("ិ", "ៅ", ["័"]),
         k("ី", "ភ", ["៍"]), k("់", "ផ", ["៉"])],
        [k("ា", "ៀ", ["ាំ"]), k("ៃ", "ឿ", ["៏"]), k("ស", "ឌ"), k("ដ", "ធ"), k("ង", "ថ"),
         k("ទ", "អ", ["ឦ"]), k("្", "ះ", ["៊"]), k("ញ", "ហ"), k("ក", "គ", ["៖"]), k("ល", "ឡ", ["ៗ"])],
        [k("ើ", "ឋ", ["ុះ"]), k("ច", "ឍ", ["ិះ"]), k("ជ", "ខ", ["ៈ"]),
         k("ព", "ឃ", ["ឭ"]), k("ប", "វ", ["ឪ"]), k("ន", "ណ", ["ឰ"]), k("ម", "ឲ", ["ឭ"])],
    ])

    /// The layout of the Khmerism keyboard: 11 columns, its last row's nine
    /// keys between shift and delete, and ំ ់ beside the space bar in place
    /// of ។ (their shift characters ។ and ?). The ៉ key holds ៏ and ៍ too,
    /// so TypingRules.adaptingDiacritic can offer them.
    static let khmerism = KhmerLayout(name: "Khmerism", rows: [
        [k("ហ", "១"), k("ណ", "២"), k("ញ", "៣"), k("យ", "៤"), k("វ", "៥"), k("៉", "៊", ["៏", "៍"]), k("ៅ", "ៈ"), k("ៃ", "៏"), k("ើ", "៍"), k("ឿ", "័"), k("ៀ", "៌")],
        [k("ដ", "៦"), k("ត", "៧"), k("ប", "៨"), k("ក", "៩"), k("ច", "០"), k("ោ", "ថ"), k("ែ", "ធ"), k("ិ", "ខ"), k("ី", "ឃ"), k("ឹ", "៎"), k("ឺ", ".")],
        [k("ស", "ឬ"), k("ន", "ឮ"), k("ម", "ឯ"), k("ង", "ឥ"), k("ល", "ឧ"), k("េ", "ឡ"), k("រ", "ឲ"), k("្", "ផ"), k("ា", "ភ"), k("ះ", "ឆ"), k("ៗ", "ឈ")],
        [k("ឌ", "ឫ"), k("ទ", "ឭ"), k("ព", "ឰ"), k("គ", "ឦ"), k("ជ", "ឪ"), k("អ", "ឱ"), k("ុ", "ឋ"), k("ូ", "ឍ"), k("ួ", "៛")],
    ], bottomKeys: [k("ំ", "។", ["៕"]), k("់", "?")])

    /// Apple's own iPhone Khmer keyboard: 12 columns with the digits on top,
    /// the desktop's \\ key (ឭ / ឮ) at the end of row 3, and ។ in row 4, so
    /// nothing sits beside the space bar. Its Option-layer characters are in
    /// the hold popup. Read from iOS's Khmer.uchr.
    static let apple = KhmerLayout(name: "Apple", rows: [
        [k("១", "!", ["1"]), k("២", "ៗ", ["2", "@"]), k("៣", "\"", ["3", "៑"]), k("៤", "៛", ["4", "$"]),
         k("៥", "%", ["5", "€"]), k("៦", "៍", ["6", "៙"]), k("៧", "័", ["7", "៚"]), k("៨", "៏", ["8", "*"]),
         k("៩", "ឰ", ["9", "("]), k("០", "ឳ", ["0", ")"]), k("ឥ", "៌", ["+"]), k("ឲ", "៎", ["="])],
        [k("ឆ", "ឈ"), k("ឹ", "ឺ"), k("េ", "ែ"), k("រ", "ឬ"), k("ត", "ទ", ["ថ"]), k("យ", "ួ"),
         k("ុ", "ូ"), k("ិ", "ី"), k("ោ", "ៅ"), k("ផ", "ភ"), k("ៀ", "ឿ", ["ឨ"]), k("ឪ", "ឧ", ["ឩ"])],
        [k("ា", "ឫ", ["ៜ"]), k("ស", "ៃ", ["ឝ"]), k("ដ", "ឌ", ["ឞ"]), k("ថ", "ធ"), k("ង", "អ"), k("ហ", "ះ"),
         k("្", "ញ"), k("ក", "គ"), k("ល", "ឡ"), k("ើ", "៖"), k("់", "៉"), k("ឭ", "ឮ")],
        [k("ឋ", "ឍ"), k("ខ", "ឃ"), k("ច", "ជ"), k("វ", "ៈ"), k("ប", "ព"), k("ន", "ណ"),
         k("ម", "ំ"), k("ឦ", "ឱ"), k("។", "៕", ["?"]), k("៊", "ឯ")],
    ], bottomKeys: [])

    /// Gboard's Khmer keyboard, read from Android screenshots and checked against the iOS app's km layout file: Apple's 12 columns
    /// with the digits on top, ុំ ។ ៊ in the last row, ( ) on shift for ៩ ០, and
    /// its symbol-page characters in the hold popup.
    static let gboard = KhmerLayout(name: "Gboard", rows: [
        [k("១", "!", ["1"]), k("២", "ៗ", ["2"]), k("៣", "\"", ["3"]), k("៤", "៛", ["4", "$"]),
         k("៥", "%", ["5"]), k("៦", "៍", ["6"]), k("៧", "័", ["7"]), k("៨", "៏", ["8"]),
         k("៩", "(", ["9", "{"]), k("០", ")", ["0", "}"]), k("ឥ", "៌", ["ឦ"]), k("ឲ", "៎", ["ឱ"])],
        [k("ឆ", "ឈ", ["@"]), k("ឹ", "ឺ", ["#"]), k("េ", "ែ"), k("រ", "ឬ", ["_"]),
         k("ត", "ទ", ["&"]), k("យ", "ួ", ["-"]), k("ុ", "ូ", ["+"]), k("ិ", "ី", ["("]),
         k("ោ", "ៅ", [")"]), k("ផ", "ភ", ["/"]), k("ៀ", "ឿ"), k("ឪ", "ឰ", ["ឧ", "ឱ", "ឳ", "ឩ", "ឨ"])],
        [k("ា", "ាំ", ["\\"]), k("ស", "ៃ", ["%"]), k("ដ", "ឌ", ["*"]), k("ថ", "ធ", ["\""]),
         k("ង", "អ", ["'"]), k("ហ", "ះ", [":"]), k("្", "ញ", [";"]), k("ក", "គ", ["!"]),
         k("ល", "ឡ", ["?"]), k("ើ", "ោះ", ["="]), k("់", "៉"), k("ឮ", "ឯ", ["ឭ", "ឰ"])],
        [k("ឋ", "ឍ", ["["]), k("ខ", "ឃ", ["]"]), k("ច", "ជ", ["{"]), k("វ", "េះ", ["}"]),
         k("ប", "ព", ["<"]), k("ន", "ណ", [">"]), k("ម", "ំ", ["|"]), k("ុំ", "ុះ", ["^"]),
         k("។", "៕"), k("៊", "?", ["៘"])],
    ], bottomKeys: [])

    /// The Khmer Smart Keyboard: NiDA's 10 columns under its own digit row
    /// (ឯ, ៌ and ៊ on shift where NiDA has " ( )), with ់ ending row 2 and
    /// ុំ ៀ ើ the last row, whose keys come out narrower. It has no hold
    /// popups; these add the characters it leaves out, as in NiDA.
    static let smart = KhmerLayout(name: "Khmer Smart Keyboard", rows: [
        [k("១", "!", ["1"]), k("២", "ៗ", ["2"]), k("៣", "ឯ", ["3", "\""]), k("៤", "៛", ["4"]),
         k("៥", "%", ["5"]), k("៦", "៍", ["6"]), k("៧", "័", ["7"]), k("៨", "៏", ["8"]),
         k("៩", "៌", ["9", "("]), k("០", "៊", ["0", ")"])],
        [k("ឆ", "ឈ"), k("ឹ", "ឺ"), k("េ", "ែ"), k("រ", "ឬ", ["ឫ"]),
         k("ត", "ទ"), k("យ", "ួ"), k("ុ", "ូ"), k("ិ", "ី", ["ឦ"]),
         k("ោ", "ៅ", ["ឱ"]), k("ផ", "ភ", ["ឩ", "ឪ", "ឧ", "ឳ", "ឰ"])],
        [k("ា", "ាំ"), k("ស", "ៃ"), k("ដ", "ឌ"), k("ថ", "ធ"),
         k("ង", "អ", ["ឥ", "ឲ"]), k("ហ", "ះ"), k("្", "ញ"), k("ក", "គ"),
         k("ល", "ឡ", ["៖"]), k("់", "៉", ["ៈ", "៎"])],
        [k("ឋ", "ឍ", ["ឮ", "ឭ"]), k("ខ", "ឃ"), k("ច", "ជ"), k("វ", "េះ"),
         k("ប", "ព"), k("ន", "ណ"), k("ម", "ំ"), k("ុំ", "ុះ"), k("ៀ", "ឿ"), k("ើ", "ោះ")],
    ])
}
