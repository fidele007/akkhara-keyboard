import XCTest

final class NinTrieCacheTests: XCTestCase {
    private func entries(_ words: [(String, [UInt8])]) -> [SwipeLexicon.Entry] {
        words.map { SwipeLexicon.Entry(word: $0.0, keys: $0.1, count: 1) }
    }

    func testResetDuringABuildIsNotCached() {
        let cache = NinTrieCache()
        var builds = 0
        let list = entries([("cat", [2, 0, 19])])
        let first = cache.trie(isKhmer: false) { builds += 1; cache.reset(); return list }
        XCTAssertEqual(first?.nodes.count, 4, "the caller still gets the trie it built")
        _ = cache.trie(isKhmer: false) { builds += 1; return list }
        XCTAssertEqual(builds, 2, "a trie built across a reset must not be kept")
    }

    func testLearnedWordRebuildsWithoutWaitingForASwipe() {
        let cache = NinTrieCache()
        _ = cache.trie(isKhmer: false) { self.entries([("cat", [2, 0, 19])]) }
        let grown = entries([("cat", [2, 0, 19]), ("dog", [3, 14, 6])])
        cache.refresh(isKhmer: false) { grown }
        // No trie() call in between: the rebuild started on refresh.
        var latest: NinTrie?
        for _ in 0 ..< 200 {
            Thread.sleep(forTimeInterval: 0.01)
            latest = cache.trie(isKhmer: false) { XCTFail("served from the rebuilt trie, no new build"); return grown }
            if latest?.nodes.count == 7 { break }
        }
        XCTAssertEqual(latest?.nodes.count, 7, "the word is in the trie before the next swipe")
    }

    func testRefreshWithoutATrieBuildsNothing() {
        let cache = NinTrieCache()
        cache.refresh(isKhmer: true) { XCTFail("no trie in use: nothing to rebuild"); return nil }
        Thread.sleep(forTimeInterval: 0.05)
    }

    func testRemoveAllDropsTheTries() {
        let cache = NinTrieCache()
        var builds = 0
        let list = entries([("cat", [2, 0, 19])])
        _ = cache.trie(isKhmer: true) { builds += 1; return list }
        cache.removeAll()
        _ = cache.trie(isKhmer: true) { builds += 1; return list }
        XCTAssertEqual(builds, 2)
    }

    func testNoLexiconYetGivesNoTrie() {
        XCTAssertNil(NinTrieCache().trie(isKhmer: false) { nil })
    }
}
