import XCTest
@testable import AkkharaKeyboard

final class CorrectionRankerTests: XCTestCase {

    /// English auto-correction's top pick on the shipped dictionary, with the
    /// same tolerance as `AkkharaCorrector.englishCorrections`.
    func testEnglishCorrectionsUseTheWordsBefore() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let path = root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path), "akkhara.sqlite not readable at \(path)")
        let tree = BKTree()
        var special: [String: String] = [:]
        dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, other, _ in
            tree.add(word, other: "")
            if !other.isEmpty { special[word] = other }
        }

        let cases: [(prevOne: String, prevTwo: String, typed: String, expected: String)] = [
            ("<s>", "do", "yui", "you"),       // "Do you", not the commoner "I"
            ("<s>", "i", "dont", "don't"),     // a dropped apostrophe
            ("<s>", "i", "cant", "can't"),
            ("<s>", "<s>", "im", "I'm"),
            ("<s>", "<s>", "teh", "the"),
            ("do", "you", "wnat", "want"),
            ("<s>", "you", "tbjnk", "think"),
            ("want", "me", "tp", "to"),
            ("<s>", "i", "hve", "have"),
            ("<s>", "<s>", "thsi", "this"),    // swapped letters
            ("i", "want", "ot", "to"),
            ("<s>", "<s>", "waht", "what"),
            ("<s>", "i", "thnik", "think"),
            ("<s>", "we", "shoudl", "should"),
            ("can", "you", "hlep", "help"),
        ]
        for c in cases {
            let top = CorrectionRanker.rank(dictionary: dictionary, tree: tree, misspelling: c.typed,
                                            lang: AkkharaDictionary.langEnglish,
                                            tolerance: c.typed.count <= 2 ? 1 : 2,
                                            prevOne: c.prevOne, prevTwo: c.prevTwo, isStartSentence: false,
                                            specialCases: special)
                .first { $0.caseInsensitiveCompare(c.typed) != .orderedSame }
            XCTAssertEqual(top, c.expected, "\(c.prevOne) \(c.prevTwo) \(c.typed)")
        }
    }
}
