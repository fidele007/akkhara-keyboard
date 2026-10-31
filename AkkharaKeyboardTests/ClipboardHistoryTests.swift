import XCTest

final class ClipboardHistoryTests: XCTestCase {

    func testPasteReturnsAtLineStartsAndWhenCandidatesAreEmpty() {
        for before in ["", "first line\n", "first line\r\n", "first line\r"] {
            XCTAssertTrue(ClipboardHistory.shouldOfferPaste(before: before, hasSuggestions: true), before)
        }
        XCTAssertTrue(ClipboardHistory.shouldOfferPaste(before: "unknown", hasSuggestions: false))
        XCTAssertFalse(ClipboardHistory.shouldOfferPaste(before: "hello", hasSuggestions: true))
        XCTAssertFalse(ClipboardHistory.shouldOfferPaste(before: "hello ", hasSuggestions: true))
        // The copy remains available after pasting; it returns on the next line.
        XCTAssertFalse(ClipboardHistory.shouldOfferPaste(before: "pasted", hasSuggestions: true))
        XCTAssertTrue(ClipboardHistory.shouldOfferPaste(before: "pasted\n", hasSuggestions: true))
    }

    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testNewestCopyGoesBelowPinnedAndDuplicatesMoveUp() {
        var items = [ClipboardItem(text: "home address", date: now, pinned: true)]
        items = ClipboardHistory.adding("one", to: items, now: now)
        items = ClipboardHistory.adding("two", to: items, now: now)
        items = ClipboardHistory.adding("one", to: items, now: now)
        XCTAssertEqual(items.map(\.text), ["home address", "one", "two"])
        // A copy of a pinned snippet leaves it where it is.
        XCTAssertEqual(ClipboardHistory.adding("home address", to: items, now: now), items)
    }

    func testSkipsCodesBlanksAndOverlongCopies() {
        for text in ["123456", "  ", "", String(repeating: "a", count: ClipboardHistory.maxLength + 1)] {
            XCTAssertEqual(ClipboardHistory.adding(text, to: [], now: now), [], text)
        }
        XCTAssertEqual(ClipboardHistory.adding("012 345 678", to: [], now: now).count, 1)
        XCTAssertEqual(ClipboardHistory.adding("123", to: [], now: now).count, 1)
    }

    func testRecentCopiesExpireAndAreCappedButPinnedStay() {
        let old = now.addingTimeInterval(-ClipboardHistory.maxAge)
        let items = [ClipboardItem(text: "pin", date: old, pinned: true), ClipboardItem(text: "old", date: old)]
        XCTAssertEqual(ClipboardHistory.pruned(items, now: now).map(\.text), ["pin"])

        var many: [ClipboardItem] = []
        for i in 0..<30 { many = ClipboardHistory.adding("copy \(i)", to: many, now: now) }
        XCTAssertEqual(many.count, ClipboardHistory.limit)
        XCTAssertEqual(many.first?.text, "copy 29")
    }

    func testPinningMovesToTopAndUnpinningRestartsTheClock() {
        let old = now.addingTimeInterval(-ClipboardHistory.maxAge + 60)
        var items = [ClipboardItem(text: "a", date: old), ClipboardItem(text: "b", date: old)]
        items = ClipboardHistory.settingPin(true, at: 1, in: items, now: now)
        XCTAssertEqual(items.map(\.text), ["b", "a"])
        XCTAssertTrue(items[0].pinned)
        items = ClipboardHistory.settingPin(false, at: 0, in: items, now: now)
        XCTAssertEqual(items.map(\.text), ["b", "a"])
        XCTAssertEqual(ClipboardHistory.pruned(items, now: now.addingTimeInterval(120)).map(\.text), ["b"])
    }
}
