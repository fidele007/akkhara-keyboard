import XCTest
@testable import AkkharaKeyboard

final class TypingRulesTests: XCTestCase {

    func testSentencesCapitaliseAtStartAndAfterSentenceEnd() {
        for text in ["", "Hi. ", "Hi!  ", "Why? ", "line\n"] {
            XCTAssertTrue(TypingRules.autoCapitalizes(before: text, type: .sentences), text)
        }
        for text in ["Hi", "Hi ", "Hi.", "e.g", "Hi, "] {
            XCTAssertFalse(TypingRules.autoCapitalizes(before: text, type: .sentences), text)
        }
    }

    func testOtherCapitalisationTypes() {
        XCTAssertTrue(TypingRules.autoCapitalizes(before: "new ", type: .words))
        XCTAssertFalse(TypingRules.autoCapitalizes(before: "new", type: .words))
        XCTAssertFalse(TypingRules.autoCapitalizes(before: "", type: .none))
        XCTAssertTrue(TypingRules.autoCapitalizes(before: "abc", type: .allCharacters))
    }

    func testPeriodShortcutNeedsOneSpaceAfterAWord() {
        XCTAssertTrue(TypingRules.isPeriodShortcut(before: "hello "))
        XCTAssertTrue(TypingRules.isPeriodShortcut(before: "at 5 "))
        for text in ["", " ", "hello", "hello. ", "hello  ", "hi, "] {
            XCTAssertFalse(TypingRules.isPeriodShortcut(before: text), text)
        }
    }

    func testSmartPunctuation() {
        func typed(_ key: String, after before: String) -> String? {
            TypingRules.smartPunctuation(key, before: before, quotes: true, dashes: true)
                .map { String(before.dropLast($0.replacing)) + $0.with }
        }
        XCTAssertEqual(typed("\"", after: ""), "“")
        XCTAssertEqual(typed("\"", after: "said “hi"), "said “hi”")
        XCTAssertEqual(typed("'", after: "don"), "don’")
        XCTAssertEqual(typed("'", after: "(“"), "(“‘")
        XCTAssertEqual(typed("-", after: "wait-"), "wait—")
        XCTAssertNil(typed("-", after: "wait"))
        XCTAssertNil(typed("a", after: ""))
        XCTAssertNil(TypingRules.smartPunctuation("'", before: "", quotes: false, dashes: true))
    }

    func testCursorMoveStepsByWholeCharactersAndClamps() {
        let text = Array("កុំ😀a")  // one Khmer cluster (3 scalars), one emoji (2 units)
        XCTAssertEqual(text.count, 3)
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 0, steps: 1) == (1, 3))
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 1, steps: 2) == (3, 3))
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 3, steps: -2) == (1, -3))
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 1, steps: -5) == (0, -3))
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 3, steps: 4) == (3, 0))
    }

    func testEnglishContextNeedsCommonEnglishWords() {
        let counts = ["you": 18168, "do": 6283, "mean": 799, "pizza": 150, "nh": 10]
        let roman: Set = ["mean", "you", "knhom"]
        func english(_ words: [String]) -> Bool {
            TypingRules.isEnglishContext(previous: words, englishCount: { counts[$0] ?? 0 },
                                         isRomanSpelling: roman.contains)
        }
        XCTAssertTrue(english(["do", "you"]))
        XCTAssertTrue(english(["", "You,"]))
        XCTAssertTrue(english(["you", "pizza"]))
        XCTAssertFalse(english(["", ""]))
        XCTAssertFalse(english(["knhom", "you"]))
        XCTAssertFalse(english(["you", "mean"]))
        XCTAssertFalse(english(["you", "nh"]))
        XCTAssertFalse(english(["you", "ខ្ញុំ"]))
    }

    func testLatinContextNeedsLatinWordsOnly() {
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["knhom", "tov"]))
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["", "Hi,"]))
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["at", "5"]))
        XCTAssertFalse(TypingRules.isLatinContext(previous: ["", ""]))
        XCTAssertFalse(TypingRules.isLatinContext(previous: ["", "5"]))
        XCTAssertFalse(TypingRules.isLatinContext(previous: ["ខ្ញុំ", "tov"]))
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["café", "ok"]))
        // The n-gram sentence-start token is not a Latin word.
        XCTAssertFalse(TypingRules.isLatinContext(previous: ["<s>", "<s>"]))
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["<s>", "Hi"]))
    }
}
