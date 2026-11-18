//
//  NinTrie.swift
//  AkkharaKit
//
//  The dictionary trie the Nintype port searches (Nintype's CompactTrie + pending-word trie,
//  research/nintype-port-spec.md "CombinedTriePath", "Route coverage per trie node"). One node
//  per key; a node ends a compact run when it has other than one child or ends a word, which is
//  where Nintype's route-coverage pruning test runs. Word frequency bytes are derived from our
//  counts (Nintype ships its own 0..255 usage bytes).
//

import Foundation

final class NinTrie {
    struct Node {
        var first: Int32 = -1     // first child
        var next: Int32 = -1      // next sibling
        var key: UInt8 = 0
        var depth: UInt8 = 0
        var wordStart: Int32 = 0  // words ending here: sorted[wordStart ..< wordStart + wordCount]
        var wordCount: Int32 = 0
        var children: Int16 = 0
        var bestByte: UInt8 = 0   // highest frequency byte of the words ending here
    }
    private(set) var nodes: [Node] = [Node()]
    let words: [SwipeLexicon.Entry]
    let maxCount: Int

    init(entries: [SwipeLexicon.Entry]) {
        words = entries.sorted { $0.keys.lexicographicallyPrecedes($1.keys) }
        maxCount = max(1, entries.map(\.count).max() ?? 1)
        var path = [0]
        var previous: [UInt8] = []
        var lastChild: [Int32] = [-1]
        for (index, entry) in words.enumerated() {
            var common = 0
            while common < previous.count, common < entry.keys.count, previous[common] == entry.keys[common] { common += 1 }
            path.removeLast(path.count - 1 - common)
            for key in entry.keys[common...] {
                let parent = path[path.count - 1]
                let node = Int32(nodes.count)
                var n = Node(); n.key = key; n.depth = UInt8(min(path.count, 255)); n.wordStart = Int32(index)
                nodes.append(n); lastChild.append(-1)
                if lastChild[parent] == -1 { nodes[parent].first = node } else { nodes[Int(lastChild[parent])].next = node }
                lastChild[parent] = node
                nodes[parent].children += 1
                path.append(Int(node))
            }
            let end = path[path.count - 1]
            if nodes[end].wordCount == 0 { nodes[end].wordStart = Int32(index) }
            nodes[end].wordCount += 1
            nodes[end].bestByte = max(nodes[end].bestByte, byte(entry.count))
            previous = entry.keys
        }
    }

    /// Our counts as Nintype's 0..255 usage byte (log scale).
    func byte(_ count: Int) -> UInt8 {
        UInt8(max(0, min(255, (255 * log(1 + Double(count)) / log(1 + Double(maxCount))).rounded())))
    }

    func child(_ n: Int, _ key: Int) -> Int? {
        var c = nodes[n].first
        while c != -1 { if Int(nodes[Int(c)].key) == key { return Int(c) }; c = nodes[Int(c)].next }
        return nil
    }

    func children(_ n: Int) -> [Int] {
        var out: [Int] = []
        var c = nodes[n].first
        while c != -1 { out.append(Int(c)); c = nodes[Int(c)].next }
        return out
    }

    func wordsAt(_ n: Int) -> ArraySlice<SwipeLexicon.Entry> {
        let s = Int(nodes[n].wordStart), c = Int(nodes[n].wordCount)
        return words[s ..< s + c]
    }

    func isWord(_ n: Int) -> Bool { nodes[n].wordCount > 0 }

    /// A compact run ends here (Nintype tests route coverage at the end of each compact node).
    func endsRun(_ n: Int) -> Bool { nodes[n].children != 1 || nodes[n].wordCount > 0 }

    /// Letters from the root to a node.
    func keys(to n: Int, parents: [Int32]) -> [Int] {
        var out: [Int] = []
        var c = n
        while c > 0 { out.append(Int(nodes[c].key)); c = Int(parents[c]) }
        return out.reversed()
    }

    /// Parent links (built once, used for route coverage words).
    private(set) lazy var parents: [Int32] = {
        var p = [Int32](repeating: 0, count: nodes.count)
        for i in nodes.indices { for c in children(i) { p[c] = Int32(i) } }
        return p
    }()

    /// Longest word length reachable below a node (longestPotentialLeft), memoised.
    private(set) lazy var longestBelow: [UInt8] = {
        var l = [UInt8](repeating: 0, count: nodes.count)
        for i in nodes.indices.reversed() {
            var best: UInt8 = 0
            for c in children(i) { best = max(best, l[c] &+ 1) }
            l[i] = best
        }
        return l
    }()

    /// Keys reachable two levels down (gatherSeconds) for the skip cache.
    func seconds(_ n: Int) -> Set<Int> {
        var s = Set<Int>()
        for c in children(n) { for g in children(c) { s.insert(Int(nodes[g].key)) } }
        return s
    }
}
