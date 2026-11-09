import XCTest

final class NTTrieTests: XCTestCase {

    private func entry(_ word: String, _ keys: [UInt8], _ count: Int) -> SwipeLexicon.Entry {
        SwipeLexicon.Entry(word: word, keys: keys, count: count)
    }

    private func walk(_ trie: NTTrie, _ keys: [UInt8]) -> Int? {
        var node = NTTrie.root
        for key in keys {
            guard let next = trie.children(of: node).first(where: { $0.key == key })?.node else { return nil }
            node = next
        }
        return node
    }

    func testWalkingKeysReachesTheWord() throws {
        let trie = NTTrie(entries: [entry("cat", [2, 0, 19], 5), entry("car", [2, 0, 17], 3)])
        let node = try XCTUnwrap(walk(trie, [2, 0, 19]))
        XCTAssertEqual(trie.words(at: node).map(\.word), ["cat"])
        XCTAssertEqual(trie.words(at: node).map(\.count), [5])
        XCTAssertNil(walk(trie, [2, 0, 1]))
    }

    func testSharedPrefixesShareNodes() {
        let trie = NTTrie(entries: [entry("cat", [2, 0, 19], 5), entry("car", [2, 0, 17], 3)])
        XCTAssertEqual(trie.nodeCount, 5)   // root, c, a, t, r
    }

    func testWordsSharingAKeySequenceShareANode() throws {
        let trie = NTTrie(entries: [entry("été", [4, 19, 4], 2), entry("ete", [4, 19, 4], 1)])
        let node = try XCTUnwrap(walk(trie, [4, 19, 4]))
        XCTAssertEqual(Set(trie.words(at: node).map(\.word)), ["été", "ete"])
    }

    /// The process's physical footprint in bytes (what a keyboard extension is limited on).
    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// Memory and speed probe for the shipped lexicons (spec milestone 1).
    func testShippedLexiconsFitTheBudget() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        for language in [KeyboardLanguage.english, .khmer] {
            let world = try XCTUnwrap(SwipeBenchmark.loadWorld(databasePath: path.path, language: language, stride: 60))
            let entries = world.decoder.lexicon.entries
            let before = footprint()
            let began = Date()
            let trie = NTTrie(entries: entries)
            let seconds = Date().timeIntervalSince(began)
            let megabytes = Double(footprint() - before) / 1_048_576
            print("NTTRIE \(language) entries \(entries.count) nodes \(trie.nodeCount) build \(String(format: "%.2f", seconds)) s footprint +\(String(format: "%.1f", megabytes)) MB")
            // The footprint is informational (inside a full run it also holds other tests' allocations);
            // the size estimate from the trie's own arrays is what is asserted.
            print("NTTRIE \(language) approximate \(String(format: "%.1f", Double(trie.approximateBytes) / 1_048_576)) MB")
            XCTAssertLessThan(trie.approximateBytes, 12_000_000, "trie memory over budget")
            withExtendedLifetime(trie) {}
            XCTAssertGreaterThan(entries.count, 1000)
            XCTAssertLessThan(seconds, 2)
        }
    }
}
