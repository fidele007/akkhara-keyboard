import XCTest
@testable import AkkharaKeyboard

final class KeyboardLogicTests: XCTestCase {

    override func setUp() {
        super.setUp()
        SharedStore.swipeEnabled = false
    }

    override func tearDown() {
        SharedStore.swipeEnabled = false
        super.tearDown()
    }

    func testKhmerPickReplacesRomanSpellingAcrossFrenchElision() {
        let languages = SharedStore.latinLanguages
        defer { SharedStore.latinLanguages = languages }
        SharedStore.latinLanguages = [.english, .french]
        func replacement(before: String, suggestion: String, replacing: String? = nil) -> String {
            TypingRules.replacementWord(before: before, word: replacing ?? "art", suggestion: suggestion)
        }
        for spelling in ["s’art", "s'art", "s’aat", "k’nhom"] {
            let before = "hello " + spelling
            let word = replacement(before: before, suggestion: "ស្អាត", replacing: String(spelling.split(whereSeparator: { $0 == "’" || $0 == "'" }).last!))
            XCTAssertEqual(word, spelling)
            XCTAssertEqual(String(before.dropLast(word.count)) + "ស្អាត", "hello ស្អាត")
        }
        // A pending correction can also name only the part after the elision.
        XCTAssertEqual(replacement(before: "s’art", suggestion: "ស្អាត", replacing: "art"), "s’art")
        XCTAssertEqual(replacement(before: "l’art", suggestion: "art"), "art")
        XCTAssertEqual(replacement(before: "12s’art", suggestion: "ស្អាត"), "s’art")
        XCTAssertEqual(replacement(before: "said ‘art", suggestion: "ស្អាត"), "art")
        XCTAssertEqual(replacement(before: "hello art", suggestion: "ស្អាត"), "art")
        XCTAssertEqual(replacement(before: "ស្អាត", suggestion: "ស្អាត", replacing: "ស្អាត"), "ស្អាត")
    }

    func testSwipeIsOffByDefault() {
        SharedStore.defaults?.removeObject(forKey: "key_swipe_mode")
        XCTAssertFalse(SharedStore.swipeEnabled,
                       "swipe changes what every drag does; it must not ship on before it is measured")
    }

    func testSwipeSettingPersists() {
        SharedStore.swipeEnabled = true
        XCTAssertTrue(SharedStore.swipeEnabled)
        SharedStore.swipeEnabled = false
        XCTAssertFalse(SharedStore.swipeEnabled)
    }

    /// A fork must not transmit keystrokes to Khmerlang's servers.
    func testNoKhmerlangEndpointRemainsInTheKeyboardSource() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // AkkharaKeyboardTests/
            .deletingLastPathComponent()      // repo root

        for dir in ["AkkharaKeyboard", "AkkharaKeyboardExtension", "AkkharaKit"] {
            let files = FileManager.default.enumerator(
                at: root.appendingPathComponent(dir), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "swift" else { continue }
                let text = try String(contentsOf: file, encoding: .utf8)
                XCTAssertFalse(text.contains("khmerlang.com"),
                               "\(file.lastPathComponent) points at Khmerlang's servers")
            }
        }
    }
}
