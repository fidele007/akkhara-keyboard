import XCTest

final class NTTrieCacheTests: XCTestCase {
    private func entries(_ words: [(String, [UInt8])]) -> [SwipeLexicon.Entry] {
        words.map { SwipeLexicon.Entry(word: $0.0, keys: $0.1, count: 1) }
    }

    func testResetDuringABuildIsNotCached() {
        let cache = NTTrieCache()
        var builds = 0
        let list = entries([("cat", [2, 0, 19])])
        let first = cache.trie(isKhmer: false) { builds += 1; cache.reset(); return list }
        XCTAssertEqual(first?.nodeCount, 4, "the caller still gets the trie it built")
        _ = cache.trie(isKhmer: false) { builds += 1; return list }
        XCTAssertEqual(builds, 2, "a trie built across a reset must not be kept")
    }

    func testStaleTrieIsServedWhileItRebuilds() {
        let cache = NTTrieCache()
        _ = cache.trie(isKhmer: false) { self.entries([("cat", [2, 0, 19])]) }
        cache.markStale(isKhmer: false)
        let grown = entries([("cat", [2, 0, 19]), ("dog", [3, 14, 6])])
        let served = cache.trie(isKhmer: false) { grown }
        XCTAssertEqual(served?.nodeCount, 4, "the old trie answers at once")
        var latest = served
        for _ in 0 ..< 200 where latest?.nodeCount != 7 {
            Thread.sleep(forTimeInterval: 0.01)
            latest = cache.trie(isKhmer: false) { grown }
        }
        XCTAssertEqual(latest?.nodeCount, 7, "the rebuild with the new word lands")
    }

    func testRemoveAllDropsTheTries() {
        let cache = NTTrieCache()
        var builds = 0
        let list = entries([("cat", [2, 0, 19])])
        _ = cache.trie(isKhmer: true) { builds += 1; return list }
        cache.removeAll()
        _ = cache.trie(isKhmer: true) { builds += 1; return list }
        XCTAssertEqual(builds, 2)
    }

    func testNoLexiconYetGivesNoTrie() {
        XCTAssertNil(NTTrieCache().trie(isKhmer: false) { nil })
    }
}
