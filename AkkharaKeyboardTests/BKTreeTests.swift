import XCTest

final class BKTreeTests: XCTestCase {

    /// The tree finds exactly what a scan of every word would.
    func testSearchMatchesBruteForce() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let path = root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path))
        var words: [String] = []
        dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, _ in words.append(word) }
        words = Array(words.prefix(3000))
        let tree = BKTree()
        words.forEach { tree.add($0, other: "") }
        XCTAssertEqual(tree.count, Set(words).count)

        for query in ["teh", "yui", "thsi", "wnat", "helo", "becuase", "a", "zzzz"] {
            let q = Array(query.unicodeScalars)
            for tolerance in 1...3 {
                let expected = Set(words.filter { Levenshtein.distance(Array($0.unicodeScalars), q) <= tolerance })
                let found = tree.search(q, tolerance: tolerance)
                XCTAssertEqual(Set(found.map(\.word)), expected, "\(query) ±\(tolerance)")
                XCTAssertEqual(found.count, expected.count, "no duplicates for \(query)")
            }
        }
    }

    func testDuplicateWordAccumulatesOther() {
        let tree = BKTree()
        tree.add("sok", other: "សុខ")
        tree.add("sok", other: "សុក")
        XCTAssertEqual(tree.count, 1)
        XCTAssertEqual(tree.search(Array("sok".unicodeScalars), tolerance: 0).first?.other, "សុខ_សុក")
    }

    /// The tree's allocation-free distance is Levenshtein.distance: every
    /// word it returns for a query is the same one brute force finds.
    func testSearchMatchesLevenshteinOnMixedScripts() {
        let words = ["afternoon", "after", "aftermath", "tomorrow", "don't", "café", "cafe", "ស្តី", "សួស្ដី", "សួស្តី",
                     "ខ្ញុំ", "knhom", "the", "teh", "from", "form", "a", "ab"]
        let tree = BKTree()
        for word in words { tree.add(word, other: "") }
        for query in ["afternon", "tomorow", "dont", "cafe", "សួស្ដី", "ស្ដី", "khnom", "fomr", "", "a", "zzzz"] {
            let q = Array(query.unicodeScalars)
            for tolerance in 1...3 {
                let found = Set(tree.search(q, tolerance: tolerance).map(\.word))
                let expected = Set(words.filter { Levenshtein.distance(Array($0.unicodeScalars), q) <= tolerance })
                XCTAssertEqual(found, expected, "\(query) tol \(tolerance)")
            }
        }
    }

    /// A search stops once its lookup is outdated, and what it cut short isn't
    /// kept for the next search of the same word.
    func testSearchStopsWhenCancelledAndIsNotCached() {
        let tree = BKTree()
        for i in 0..<5000 { tree.add("word\(i)abc", other: "") }
        let query = Array("wrod12abc".unicodeScalars)
        let cut = SearchCancellation.run({ true }) { tree.search(query, tolerance: 3) }
        XCTAssertTrue(cut.isEmpty)
        XCTAssertFalse(tree.search(query, tolerance: 3).isEmpty)
    }
}
