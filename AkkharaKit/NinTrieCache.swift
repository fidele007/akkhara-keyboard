//
//  NinTrieCache.swift
//  AkkharaKit
//
//  The tries NintypeDecoder searches, one per language, built from a lexicon on
//  first use. A trie takes about a second to build, so one that has only gone
//  stale (a word was learned) keeps answering while a fresh one builds in the
//  background; one built across a reset (the lexicon itself was replaced) is
//  never kept.
//

import Foundation

final class NinTrieCache {
    private let lock = NSLock()
    private var tries: [Bool: NinTrie] = [:]
    /// Bumped by `refresh`; the value a trie was built at says whether it is behind.
    private var changes: [Bool: Int] = [:]
    private var builtAt: [Bool: Int] = [:]
    private var rebuilding: Set<Bool> = []
    /// Bumped by `reset` and `removeAll`: a build started under an older one is not stored.
    private var epoch = 0

    /// The trie for a language, nil when `entries` has no lexicon yet. A missing trie is built on
    /// the calling thread; a stale one is returned at once while a rebuild runs on another.
    func trie(isKhmer: Bool, entries: @escaping () -> [SwipeLexicon.Entry]?) -> NinTrie? {
        lock.lock()
        if let cached = tries[isKhmer] {
            let stale = builtAt[isKhmer] != changes[isKhmer, default: 0]
            if stale, !rebuilding.contains(isKhmer) {
                rebuilding.insert(isKhmer)
                lock.unlock()
                DispatchQueue.global(qos: .utility).async { _ = self.build(isKhmer, entries) }
            } else {
                lock.unlock()
            }
            return cached
        }
        lock.unlock()
        return build(isKhmer, entries)
    }

    private func build(_ isKhmer: Bool, _ entries: () -> [SwipeLexicon.Entry]?) -> NinTrie? {
        lock.lock()
        let epoch = self.epoch, mark = changes[isKhmer, default: 0]
        lock.unlock()
        let built = entries().map { NinTrie(entries: $0) }
        lock.lock()
        rebuilding.remove(isKhmer)
        if let built, epoch == self.epoch {
            tries[isKhmer] = built
            builtAt[isKhmer] = mark
        }
        lock.unlock()
        return built
    }

    /// A word was learned: rebuild now, in the background, so the next swipe already has it (a build
    /// takes tens of milliseconds). Nothing happens while no trie is in use.
    func refresh(isKhmer: Bool, entries: @escaping () -> [SwipeLexicon.Entry]?) {
        lock.lock()
        changes[isKhmer, default: 0] += 1
        guard tries[isKhmer] != nil, !rebuilding.contains(isKhmer) else { lock.unlock(); return }
        rebuilding.insert(isKhmer)
        lock.unlock()
        DispatchQueue.global(qos: .utility).async { _ = self.build(isKhmer, entries) }
    }

    /// The lexicon was replaced (layout, languages or mappings changed): nothing built so far applies.
    func reset() { removeAll() }

    /// Drop every trie, to give the memory back.
    func removeAll() {
        lock.lock()
        epoch += 1
        tries = [:]; builtAt = [:]; changes = [:]
        lock.unlock()
    }
}
