//
//  EmojiCatalog.swift
//  AkkharaKit
//
//  The emoji offered by the keyboard's emoji panel, grouped into the system
//  keyboard's tabs and searchable by their CLDR names. Read from emoji.tsv,
//  generated from Unicode's emoji-test.txt by tools/make_emoji_list.py, and
//  offered for typed words from emoji-keywords.tsv, generated from CLDR's
//  English and Khmer annotations by tools/make_emoji_keywords.py.
//

import Foundation

enum EmojiCatalog {

    struct Emoji {
        let text: String
        let name: String
        fileprivate let words: [Substring]
        /// The five skin-tone versions, lightest first; empty when it has none.
        var skinTones: [String] = []
    }

    struct Category {
        let name: String
        /// SF Symbol for the category's tab.
        let icon: String
        let emoji: [Emoji]
    }

    /// The system keyboard's tabs in its order (Activity before Travel,
    /// unlike Unicode's), with the nearest SF Symbol to each of its icons.
    static let tabs = [
        ("Smileys & Emotion", "face.smiling"), ("Animals & Nature", "dog"), ("Food & Drink", "fork.knife"),
        ("Activities", "soccerball"), ("Travel & Places", "car"), ("Objects", "lightbulb"),
        ("Symbols", "heart"), ("Flags", "flag")
    ]

    static let categories: [Category] = {
        guard let url = EngineResources.url(forResource: "emoji", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        typealias Row = (text: String, version: Double, name: String, tones: [String], tonesVersion: Double)
        var groups: [(name: String, emoji: [Row])] = []
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            if fields.count == 1 {
                groups.append((String(line), []))
            } else if fields.count >= 3, !groups.isEmpty {
                let tones = fields.count == 5 ? fields[3].split(separator: " ").map(String.init) : []
                groups[groups.count - 1].emoji.append((String(fields[0]), Double(fields[1]) ?? 0, String(fields[2]),
                                                       tones, fields.count == 5 ? Double(fields[4]) ?? 0 : 0))
            }
        }
        // Emoji newer than the OS would draw as empty boxes. The newest
        // version whose characters the OS knows stands in for the emoji
        // font's version, which also drops new sequences of old characters.
        let assigned = { (text: String) in text.unicodeScalars.allSatisfy { $0.properties.age != nil } }
        let supported = groups.flatMap(\.emoji).filter { assigned($0.text) }.map(\.version).max() ?? 0
        return tabs.compactMap { name, icon in
            guard let group = groups.first(where: { $0.name == name }) else { return nil }
            return Category(name: group.name, icon: icon,
                            emoji: group.emoji.filter { $0.version <= supported && assigned($0.text) }.map {
                                Emoji(text: $0.text, name: $0.name,
                                      words: $0.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }),
                                      skinTones: $0.tonesVersion <= supported ? $0.tones : [])
                            })
        }
    }()

    static let all = categories.flatMap(\.emoji)
    /// Every emoji and skin-tone version by its text (recents store either).
    static let byText = Dictionary(all.flatMap { emoji in
        [(emoji.text, emoji)] + emoji.skinTones.map { ($0, Emoji(text: $0, name: emoji.name, words: emoji.words)) }
    }, uniquingKeysWith: { first, _ in first })

    /// Emoji whose name has a word, or that have a CLDR keyword, starting
    /// with each word of `query`, so "smi fa" finds 😊 and ឆ្ finds 🐈. An
    /// empty query matches everything.
    static func search(_ query: String) -> [Emoji] {
        let terms = query.lowercased().split(whereSeparator: {
            // Not on Khmer's vowel signs, which aren't letters either.
            $0.isWhitespace || ($0.isASCII && !$0.isLetter && !$0.isNumber)
        })
        guard !terms.isEmpty else { return all }
        // ponytail: scans every keyword per term, ~3k keys; index by prefix if it lags.
        let tagged = terms.map { term in
            // By scalar: hasPrefix compares whole clusters, so ក wouldn't prefix កែ.
            Set(keywords.lazy.filter { $0.key.unicodeScalars.starts(with: term.unicodeScalars) }.flatMap(\.value))
        }
        return all.filter { emoji in
            zip(terms, tagged).allSatisfy { term, tagged in
                tagged.contains(emoji.text) || emoji.words.contains { $0.hasPrefix(term) }
            }
        }
    }

    /// The emoji the suggestion bar offers for the typed `word`, best first:
    /// "cat" → 🐈, ឆ្មា → 🐈, "love" → ❤️. Empty for most words; emoji the
    /// OS can't draw are left out.
    static func suggestions(for word: String) -> [String] {
        keywords[word.lowercased()]?.filter { byText[$0] != nil } ?? []
    }

    private static let keywords: [String: [String]] = {
        guard let url = EngineResources.url(forResource: "emoji-keywords", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var keywords: [String: [String]] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            guard fields.count == 2 else { continue }
            keywords[String(fields[0])] = fields[1].split(separator: " ").map(String.init)
        }
        return keywords
    }()
}
