//
//  PersonalNgrams.swift
//  AkkharaKit
//
//  The user's own word, word-pair and word-triple counts, learned on-device
//  from what they type. Keys use the dictionary's n-gram format ("word",
//  "prev word", "prevprev prev word", with "<s>" marking a sentence start),
//  so AkkharaDictionary can blend them into every query it answers.
//
//  Thread-safe: learned on the main thread, read from the suggestion queue.
//

import Foundation

final class PersonalNgrams {

    /// Entries kept before the least-used half is dropped.
    static let maxEntries = 20_000

    private let lock = NSLock()
    private var counts: [String: Int] {
        didSet { changes += 1 }
    }
    private var changes = 0

    /// Changes with every edit to the counts: a result computed from them
    /// holds while it's the same.
    var version: Int {
        lock.lock(); defer { lock.unlock() }
        return changes
    }

    init(counts: [String: Int] = [:]) {
        self.counts = counts
    }

    /// Restores a store saved with `data()`; nil if the data is unreadable.
    convenience init?(data: Data) {
        guard let counts = try? JSONDecoder().decode([String: Int].self, from: data) else { return nil }
        self.init(counts: counts)
    }

    func data() -> Data? {
        lock.lock(); defer { lock.unlock() }
        return try? JSONEncoder().encode(counts)
    }

    /// Count one use of `word` after the context words `prevOne prevTwo`
    /// (older first, "<s>" at a sentence start, empty when unknown).
    func learn(_ word: String, prevOne: String, prevTwo: String) {
        guard !word.isEmpty, !word.contains(" ") else { return }
        var keys = [word]
        if !prevTwo.isEmpty {
            keys.append("\(prevTwo) \(word)")
            if !prevOne.isEmpty { keys.append("\(prevOne) \(prevTwo) \(word)") }
        }
        lock.lock(); defer { lock.unlock() }
        for key in keys { counts[key, default: 0] += 1 }
        if counts.count > Self.maxEntries { prune(keeping: keys) }
    }

    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        counts = [:]
    }

    /// Take `other`'s counts (a restored backup).
    func replace(with other: PersonalNgrams) {
        other.lock.lock()
        let new = other.counts
        other.lock.unlock()
        lock.lock(); defer { lock.unlock() }
        counts = new
    }

    /// Learned single words with their counts, n-grams left out.
    func wordCounts() -> [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return counts.filter { !$0.key.contains(" ") }
    }

    /// Forget `words`, along with every n-gram that mentions one of them:
    /// a word the user removed must not come back through its context.
    func remove(_ words: Set<String>) {
        guard !words.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        counts = counts.filter { entry in
            !entry.key.split(separator: " ").contains { words.contains(String($0)) }
        }
    }

    /// Counts for exact keys; keys never learned are absent.
    func counts(for keys: [String]) -> [String: Int] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: Int] = [:]
        for key in keys {
            if let count = counts[key] { out[key] = count }
        }
        return out
    }

    /// The share of a word's probability the user's own counts supply when
    /// mixed into a model's (`adapted`), as a cache language model does.
    /// ponytail: fixed; measure it on one writer's held-out text if learned
    /// habits are too weak or too strong against the neural model.
    static let adaptationWeight = 0.15

    /// `probabilities` (P(word | sentence) from a model) mixed with the
    /// user's own P(word | `prevTwo`), by `adaptationWeight`: their pair's
    /// share of the pairs after `prevTwo`, else their word's share of all
    /// their words, discounted by 0.4. Unchanged while nothing is learned.
    func adapted(_ probabilities: [String: Double], prevTwo: String) -> [String: Double] {
        lock.lock(); defer { lock.unlock() }
        let total = counts.filter { !$0.key.contains(" ") }.values.reduce(0, +)
        guard total > 0 else { return probabilities }
        // Pairs after `prevTwo`, whose count alone may never have been learned.
        let pairPrefix = prevTwo + " "
        let context = counts.reduce(0) { sum, entry in
            entry.key.hasPrefix(pairPrefix) && !entry.key.dropFirst(pairPrefix.count).contains(" ") ? sum + entry.value : sum
        }
        return Dictionary(uniqueKeysWithValues: probabilities.map { word, p in
            let pair = context > 0 ? counts["\(prevTwo) \(word)"] : nil
            let mine = pair.map { Double($0) / Double(context) } ?? 0.4 * Double(counts[word] ?? 0) / Double(total)
            return (word, (1 - Self.adaptationWeight) * p + Self.adaptationWeight * mine)
        })
    }

    /// Learned words (unigrams) starting with `prefix`, other than `prefix`
    /// itself.
    /// ponytail: linear scan of up to `maxEntries` keys per keystroke; keep a
    /// sorted unigram index if it ever shows up in a profile.
    func completions(prefix: String) -> [(word: String, count: Int)] {
        lock.lock(); defer { lock.unlock() }
        return counts.compactMap { key, count in
            key != prefix && key.hasPrefix(prefix) && !key.contains(" ") ? (key, count) : nil
        }
    }

    /// Words learned right after `context` (one word for pairs, two
    /// space-separated words for triples).
    func continuations(of context: String) -> [(word: String, count: Int)] {
        let prefix = context + " "
        lock.lock(); defer { lock.unlock() }
        return counts.compactMap { key, count in
            guard key.hasPrefix(prefix) else { return nil }
            let word = key.dropFirst(prefix.count)
            return word.isEmpty || word.contains(" ") ? nil : (String(word), count)
        }
    }

    /// Drops the least-used half, except `recent` (just learned, so still
    /// at a low count). Caller holds the lock.
    /// ponytail: no recency beyond that; add a last-used stamp if stale
    /// habits linger.
    private func prune(keeping recent: [String]) {
        let kept = counts.sorted { $0.value > $1.value }.prefix(Self.maxEntries / 2)
        var pruned = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        for key in recent { pruned[key] = counts[key] }
        counts = pruned
    }
}
