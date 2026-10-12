//
//  BKTree.swift
//  AkkharaKit
//
//  Burkhard-Keller tree over the keyboard-aware edit distance, ported from the
//  Android Bktree. Enables retrieval of all dictionary words within a given edit
//  distance of a query word (used for fuzzy spelling correction and roman→Khmer).
//
//  Stored as flat arrays indexed by node (children as a first-child /
//  next-sibling list) rather than one object and one dictionary per node:
//  ~40 bytes a word instead of ~220, which is what lets the keyboard
//  extension hold a tree per Latin language within its memory budget.
//  Characters are derived on demand for the same reason.
//

import Foundation

struct BKResult {
    let word: String
    let distance: Int
    let other: String
}

final class BKTree {
    private var words: [String] = []
    private var others: [String] = []
    private var firstChild: [Int32] = []
    private var nextSibling: [Int32] = []
    /// Each node's distance from its parent: the edge label.
    private var edge: [UInt8] = []
    /// What counts as a one-slip substitution. Fixed for the tree's life: its
    /// pruning is only valid while every distance is measured the same way.
    private let table: Levenshtein.Table

    init(table: Levenshtein.Table = Levenshtein.defaultTable) {
        self.table = table
    }

    var count: Int { words.count }

    func add(_ word: String, other: String) {
        guard !words.isEmpty else {
            append(word, other: other, edge: 0)
            return
        }
        let chars = Array(word.unicodeScalars)
        var node = 0
        while true {
            let distance = Levenshtein.distance(Array(words[node].unicodeScalars), chars, table: table)
            if distance == 0 {
                // Same word already present: accumulate the alternate payload.
                others[node] = others[node] + "_" + other
                return
            }
            if let child = child(of: node, at: distance) {
                node = child
                continue
            }
            let new = append(word, other: other, edge: UInt8(min(distance, 255)))
            nextSibling[new] = firstChild[node]
            firstChild[node] = Int32(new)
            return
        }
    }

    /// All words within `tolerance` edit distance of `query`.
    func search(_ query: [Unicode.Scalar], tolerance: Int) -> [BKResult] {
        guard !words.isEmpty else { return [] }
        var results: [BKResult] = []
        var stack = [0]
        while let node = stack.popLast() {
            // Same argument order as add — the tree's pruning is only valid
            // when insertion and lookup measure distance identically.
            let distance = Levenshtein.distance(Array(words[node].unicodeScalars), query, table: table)
            if distance <= tolerance {
                results.append(BKResult(word: words[node], distance: distance, other: others[node]))
            }
            let low = max(1, distance - tolerance), high = distance + tolerance
            var child = firstChild[node]
            while child >= 0 {
                let d = Int(edge[Int(child)])
                if d >= low && d <= high { stack.append(Int(child)) }
                child = nextSibling[Int(child)]
            }
        }
        return results
    }

    private func child(of node: Int, at distance: Int) -> Int? {
        var child = firstChild[node]
        while child >= 0 {
            if Int(edge[Int(child)]) == distance { return Int(child) }
            child = nextSibling[Int(child)]
        }
        return nil
    }

    @discardableResult
    private func append(_ word: String, other: String, edge distance: UInt8) -> Int {
        words.append(word)
        others.append(other)
        firstChild.append(-1)
        nextSibling.append(-1)
        edge.append(distance)
        return words.count - 1
    }
}
