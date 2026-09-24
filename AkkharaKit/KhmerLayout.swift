//
//  KhmerLayout.swift
//  AkkharaKit
//
//  The character keys of the Khmer alphabet page, as data: the three built-in
//  layouts plus any the user makes, imports or exports as JSON. Function keys
//  (shift, delete, the bottom row) stay fixed in KeyboardLayouts, so a layout
//  can never lose a way to type, delete or switch keyboards.
//

import CoreGraphics
import Foundation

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

    var id: String { name }

    static let maxKeysPerRow = 12

    /// Why a layout (typically an imported file) cannot be used.
    enum ValidationError: LocalizedError, Equatable {
        case emptyName
        case wrongRowCount
        case badRow(Int)
        case emptyKey(row: Int)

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
            }
        }
    }

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw ValidationError.emptyName }
        guard (3...4).contains(rows.count) else { throw ValidationError.wrongRowCount }
        for (index, row) in rows.enumerated() {
            let limit = index == rows.count - 1 ? Self.maxKeysPerRow - 2 : Self.maxKeysPerRow
            guard (1...limit).contains(row.count) else { throw ValidationError.badRow(index) }
            guard row.allSatisfy({ !$0.label.isEmpty }) else { throw ValidationError.emptyKey(row: index) }
        }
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
    /// sets it, counting shift and delete as one column each on row 3.
    var keyWidth: CGFloat {
        let columns = max(rows.map(\.count).max() ?? 10, (rows.last?.count ?? 8) + 2, 1)
        return 100 / CGFloat(columns)
    }

    /// Shift and delete share whatever row 3's characters leave, but are never
    /// narrower than a character key.
    var sideKeyWidth: CGFloat {
        max(keyWidth, (100 - CGFloat(rows.last?.count ?? 0) * keyWidth) / 2)
    }
}

// MARK: - Built-in layouts

extension KhmerLayout {

    private static func k(_ label: String, _ shift: String? = nil, _ alternates: [String]? = nil) -> KeySpec {
        KeySpec(label: label, shift: shift, alternates: alternates)
    }

    static let builtIns: [KhmerLayout] = [nida, nida.withDigitRow, nida11, nida11.withDigitRow,
                                          khmerlang, khmerlang.withDigitRow]

    var hasDigitRow: Bool { rows.count == 4 }

    /// Khmer digits, Latin digits on shift, and NiDA's shifted number-row
    /// signs in the hold popup. Swipe ignores popups on number keys (see
    /// SwipeLexicon), so ៍ ័ ៏ still decode to their letter-row keys.
    static let digitRow: [KeySpec] = [
        k("១", "1", ["!"]), k("២", "2", ["ៗ"]), k("៣", "3", ["\""]), k("៤", "4", ["៛"]),
        k("៥", "5", ["%"]), k("៦", "6", ["៍"]), k("៧", "7", ["័"]), k("៨", "8", ["៏"]),
        k("៩", "9", ["("]), k("០", "0", [")"]),
    ]

    /// The same layout with the digit row on top. Not localized: the name is
    /// how the selection is stored, and the extension has no string catalog.
    /// Wider layouts fill the extra column with ៛ rather than NiDA's ឥ, which
    /// would take ឥ away from ង for swipe.
    var withDigitRow: KhmerLayout {
        let columns = rows.map(\.count).max() ?? 10
        let digits = Self.digitRow + (columns > 10 ? [Self.k("៛", "$", ["៌"])] : [])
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
         k("ល", "ឡ", ["៖"]), k("ើ", "ោះ")],
        [k("ឋ", "ឍ", ["ឮ", "ឭ"]), k("ខ", "ឃ"), k("ច", "ជ"), k("វ", "េះ"),
         k("ប", "ព"), k("ន", "ណ"), k("ម", "ំ"), k("់", "៉", ["៊", "ៈ", "៍", "័", "៌", "៏", "៎"])],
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
}
