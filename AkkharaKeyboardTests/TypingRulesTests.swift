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
}
