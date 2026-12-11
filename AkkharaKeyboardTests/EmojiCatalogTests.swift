import XCTest
@testable import AkkharaKeyboard

final class EmojiCatalogTests: XCTestCase {

    func testSearchMatchesNameWordPrefixes() {
        XCTAssertTrue(EmojiCatalog.search("grin").map(\.text).contains("😀"))
        XCTAssertTrue(EmojiCatalog.search("smi fa").map(\.text).contains("😊"))
        XCTAssertTrue(EmojiCatalog.search("HEART").map(\.text).contains("❤\u{FE0F}"))
        XCTAssertTrue(EmojiCatalog.search("zzqx").isEmpty)
        XCTAssertTrue(EmojiCatalog.search("កង្ក").map(\.text).contains("🐸"))
        XCTAssertEqual(EmojiCatalog.search(" ").count, EmojiCatalog.all.count)
    }

    func testCatalogSkipsModifiersAndFlagHalves() {
        let texts = Set(EmojiCatalog.all.map(\.text))
        XCTAssertFalse(texts.contains("\u{1F3FB}"))
        XCTAssertFalse(texts.contains("\u{1F1FA}"))
        XCTAssertGreaterThan(texts.count, 1000)
    }

    func testCategoriesFollowTheSystemKeyboardTabs() {
        let categories = EmojiCatalog.categories
        XCTAssertEqual(categories.map(\.name), ["Smileys & Emotion", "Animals & Nature", "Food & Drink",
                                               "Activities", "Travel & Places", "Objects", "Symbols", "Flags"])
        XCTAssertEqual(categories.first?.emoji.first?.text, "😀")
        XCTAssertTrue(categories.last!.emoji.map(\.text).contains("🇰🇭"))
        XCTAssertTrue(EmojiCatalog.search("cambodia").map(\.text).contains("🇰🇭"))
    }

    func testSkinTonesApplyOneToneThroughout() {
        let wave = EmojiCatalog.byText["👋"]
        XCTAssertEqual(wave?.skinTones, ["👋🏻", "👋🏼", "👋🏽", "👋🏾", "👋🏿"])
        XCTAssertEqual(EmojiCatalog.byText["👨‍💻"]?.skinTones.last, "👨🏿‍💻")
        XCTAssertEqual(EmojiCatalog.byText["👋🏽"]?.name, "waving hand")   // a toned recent resolves
        XCTAssertEqual(EmojiCatalog.byText["😀"]?.skinTones, [])
    }

    func testSuggestionsForTypedWords() {
        XCTAssertEqual(EmojiCatalog.suggestions(for: "cat").first, "🐈")
        XCTAssertEqual(EmojiCatalog.suggestions(for: "Love").first, "❤\u{FE0F}")
        XCTAssertEqual(EmojiCatalog.suggestions(for: "ឆ្មា").first, "🐈")
        XCTAssertEqual(EmojiCatalog.suggestions(for: "cambodia"), ["🇰🇭"])
        // A keyword that is a stem of an emoji's name, or names few emoji.
        XCTAssertEqual(EmojiCatalog.suggestions(for: "smirk"), ["😏"])
        XCTAssertEqual(EmojiCatalog.suggestions(for: "shake").first, "🤝")
        XCTAssertEqual(EmojiCatalog.suggestions(for: "hilarious").first, "😂")
        // A base word whose CLDR keyword is only inflected: think, not just thinking.
        XCTAssertEqual(EmojiCatalog.suggestions(for: "Think").prefix(2), ["🤔", "💭"])
        XCTAssertEqual(EmojiCatalog.suggestions(for: "dance").first, "💃")
        XCTAssertEqual(EmojiCatalog.suggestions(for: "hug").first, "🤗")
        // A word of a Khmer phrase: គ្រវីក្បាល → គ្រវី + ក្បាល.
        XCTAssertEqual(EmojiCatalog.suggestions(for: "គ្រវីក្បាល"), ["🙂‍↔️"])
        XCTAssertEqual(EmojiCatalog.suggestions(for: "គ្រវី"), ["🙂‍↔️"])
        XCTAssertTrue(EmojiCatalog.suggestions(for: "ក្បាល").contains("🧠"))
        // Even when the dictionary knows the phrase as one word: ធូរចិត្ត → ធូរ + ចិត្ត.
        XCTAssertTrue(EmojiCatalog.suggestions(for: "ធូរ").contains("😮\u{200D}💨"))
        // Everyday words aren't offered an emoji.
        for word in ["the", "not", "one", "a", "មិន", "no", "fall", "zzqx", ""] {
            XCTAssertEqual(EmojiCatalog.suggestions(for: word), [], word)
        }
    }
}
