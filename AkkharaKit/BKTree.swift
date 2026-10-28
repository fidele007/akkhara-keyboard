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

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Lets the keystroke that outdates a lookup stop the tree search inside it.
/// The suggestion queue runs one lookup at a time, with its cancel check set
/// for the thread (`run`); a search on that thread polls it and returns
/// nothing once it says so. Callers must not keep what a cancelled lookup
/// computed (`isCancelled`).
enum SearchCancellation {
    /// A class so the closure can be a task-local value, which must be Sendable.
    private final class Probe: @unchecked Sendable {
        let cancelled: () -> Bool
        init(_ cancelled: @escaping () -> Bool) { self.cancelled = cancelled }
    }

    /// Thread-local outside a task, which is where the keyboard searches.
    @TaskLocal private static var current: Probe?

    static func run<T>(_ cancelled: @escaping () -> Bool, _ body: () -> T) -> T {
        $current.withValue(Probe(cancelled), operation: body)
    }

    /// Whether the lookup running on this thread has been outdated.
    static var isCancelled: Bool { current?.cancelled() ?? false }

    fileprivate static var probe: (() -> Bool)? { current?.cancelled }
}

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
    /// `table` as a lookup that hashes nothing for ASCII pairs: the search
    /// measures a distance per node it visits, a dictionary lookup per cell.
    private let costs: SubstitutionCosts
    /// The last search: a keystroke asks the same tree for the same word
    /// twice (auto-correction, then the bar's candidates), the second at the
    /// same tolerance or lower, which the first's results answer.
    private let lastLock = NSLock()
    private var last: (query: [UInt32], tolerance: Int, results: [BKResult])?

    init(table: Levenshtein.Table = Levenshtein.defaultTable) {
        self.table = table
        self.costs = SubstitutionCosts(table)
    }

    var count: Int { words.count }

    func add(_ word: String, other: String) {
        lastLock.lock(); last = nil; lastLock.unlock()
        guard !words.isEmpty else {
            append(word, other: other, edge: 0)
            return
        }
        let chars = word.unicodeScalars.map(\.value)
        var scratch = [UInt32](), rows = [Int]()
        var node = 0
        while true {
            let distance = distance(to: node, chars, scratch: &scratch, rows: &rows)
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
        let query = query.map(\.value)
        lastLock.lock()
        if let last, last.query == query, last.tolerance >= tolerance {
            lastLock.unlock()
            return last.results.filter { $0.distance <= tolerance }
        }
        lastLock.unlock()
        var results: [BKResult] = []
        var stack = [0]
        let cancelled = SearchCancellation.probe
        var visited = 0, aborted = false
        defer {
            if !aborted { lastLock.lock(); last = (query, tolerance, results); lastLock.unlock() }
        }
        var scratch = [UInt32](), rows = [Int]()
        while let node = stack.popLast() {
            visited += 1
            if visited & 255 == 0, cancelled?() == true { aborted = true; return [] }
            // Same argument order as add — the tree's pruning is only valid
            // when insertion and lookup measure distance identically.
            let distance = distance(to: node, query, scratch: &scratch, rows: &rows)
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

    /// `Levenshtein.distance(word of node, query, table)` without allocating:
    /// the node's scalars and the two rows of the table are reused between nodes.
    private func distance(to node: Int, _ query: [UInt32], scratch: inout [UInt32], rows: inout [Int]) -> Int {
        scratch.removeAll(keepingCapacity: true)
        for scalar in words[node].unicodeScalars { scratch.append(scalar.value) }
        let width = scratch.count + 1
        if rows.count < 2 * width { rows = [Int](repeating: 0, count: 2 * max(width, 64)) }
        return rows.withUnsafeMutableBufferPointer { rows in
            var cost = rows.baseAddress!, newCost = rows.baseAddress! + width
            for j in 0..<width { cost[j] = j }
            for i in 1..<(query.count + 1) {
                newCost[0] = i
                let typed = query[i - 1]
                for j in 1..<width {
                    let replace = cost[j - 1] + costs.cost(scratch[j - 1], typed)
                    newCost[j] = min(cost[j] + 1, newCost[j - 1] + 1, replace)
                }
                swap(&cost, &newCost)
            }
            return cost[width - 1]
        }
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

/// `Levenshtein.Table` with the pairs of ASCII scalars (QWERTY, Latin
/// romanisation) in a flat array.
struct SubstitutionCosts {
    private let table: Levenshtein.Table
    private var ascii = [UInt8](repeating: 0, count: 128 * 128)

    init(_ table: Levenshtein.Table) {
        self.table = table
        for a in 0..<128 {
            guard let neighbours = table[Unicode.Scalar(UInt8(a))] else { continue }
            for b in neighbours where b.value < 128 { ascii[a << 7 | Int(b.value)] = 1 }
        }
    }

    /// The cost of substituting `b` for `a`, as `Levenshtein.costOfSubstitution`.
    func cost(_ a: UInt32, _ b: UInt32) -> Int {
        if a == b { return 0 }
        if a < 128, b < 128 { return ascii[Int(a) << 7 | Int(b)] != 0 ? 1 : 2 }
        guard let x = Unicode.Scalar(a), let y = Unicode.Scalar(b) else { return 2 }
        return table[x]?.contains(y) == true ? 1 : 2
    }
}
