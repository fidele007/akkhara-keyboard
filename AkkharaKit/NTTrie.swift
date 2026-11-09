//
//  NTTrie.swift
//  AkkharaKit
//
//  A trie over key sequences, for NintypeDecoder's search: every dictionary
//  word is a path of key indices, so a search advances one letter at a time
//  and never needs endpoint pruning. Flat arrays rather than a class per
//  node: the English and French lexicons hold a quarter-million sequences.
//

import Foundation

struct NTTrie {
    static let root = 0

    private(set) var nodeCount = 1
    private var firstChild: [Int32] = [-1]
    private var nextSibling: [Int32] = [-1]
    private var nodeKey: [UInt8] = [0]
    /// Words ending at a node are contiguous in `sorted`: equal key sequences sort together.
    private var wordStart: [Int32] = [0]
    private var wordCount: [Int32] = [0]
    private let sorted: [SwipeLexicon.Entry]
    /// The largest word count, to scale a word's prior.
    let maxCount: Int

    init(entries: [SwipeLexicon.Entry]) {
        sorted = entries.sorted { $0.keys.lexicographicallyPrecedes($1.keys) }
        maxCount = entries.map(\.count).max() ?? 1
        var lastChild: [Int32] = [-1]
        var path = [0]                      // path[i]: the node after i keys of the previous entry
        var previous: [UInt8] = []
        for (index, entry) in sorted.enumerated() {
            var common = 0
            while common < previous.count, common < entry.keys.count, previous[common] == entry.keys[common] { common += 1 }
            path.removeLast(path.count - 1 - common)
            for key in entry.keys[common...] {
                let parent = path[path.count - 1]
                let node = Int32(nodeCount)
                nodeCount += 1
                firstChild.append(-1); nextSibling.append(-1); nodeKey.append(key)
                wordStart.append(0); wordCount.append(0); lastChild.append(-1)
                if lastChild[parent] < 0 { firstChild[parent] = node } else { nextSibling[Int(lastChild[parent])] = node }
                lastChild[parent] = node
                path.append(Int(node))
            }
            let node = path[path.count - 1]
            if wordCount[node] == 0 { wordStart[node] = Int32(index) }
            wordCount[node] += 1
            previous = entry.keys
        }
    }

    /// Bytes held by the node arrays and the sorted entry slots; the words themselves are shared with the lexicon.
    /// The English and French lexicons together hold about 2.4 times the English-only 64k entries measured in tests.
    var approximateBytes: Int { nodeCount * 17 + sorted.count * MemoryLayout<SwipeLexicon.Entry>.stride }

    func children(of node: Int) -> [(key: UInt8, node: Int)] {
        var out: [(key: UInt8, node: Int)] = []
        var child = firstChild[node]
        while child >= 0 {
            out.append((nodeKey[Int(child)], Int(child)))
            child = nextSibling[Int(child)]
        }
        return out
    }

    func words(at node: Int) -> [(word: String, count: Int)] {
        let start = Int(wordStart[node])
        return sorted[start ..< start + Int(wordCount[node])].map { ($0.word, $0.count) }
    }
}
