//
//  ClipboardHistory.swift
//  AkkharaKit
//
//  What the keyboard's clipboard panel lists: pinned snippets, which stay
//  until deleted, then recent copies, newest first, which expire after a day.
//

import Foundation

struct ClipboardItem: Codable, Equatable {
    var text: String
    var date: Date
    var pinned = false
}

enum ClipboardHistory {
    /// Reoffer the current copy at a line start or when there are no candidates.
    static func shouldOfferPaste(before: String, hasSuggestions: Bool) -> Bool {
        before.isEmpty || before.last?.isNewline == true || !hasSuggestions
    }

    static let limit = 20
    static let maxAge: TimeInterval = 24 * 60 * 60
    /// The history lives in the App Group's UserDefaults, so very long copies
    /// aren't kept.
    static let maxLength = 10_000

    /// `items` with `text` as the newest recent copy. A one-time code, a
    /// blank or overlong copy, or one already pinned leaves them as they are.
    static func adding(_ text: String, to items: [ClipboardItem], now: Date = Date()) -> [ClipboardItem] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, text.count <= maxLength, !looksLikeCode(trimmed),
              !items.contains(where: { $0.pinned && $0.text == text }) else { return pruned(items, now: now) }
        var items = items.filter { $0.text != text }
        items.insert(ClipboardItem(text: text, date: now), at: items.firstIndex { !$0.pinned } ?? items.count)
        return pruned(items, now: now)
    }

    /// `items` with the one at `index` pinned or unpinned. An unpinned item
    /// counts as copied now, so it doesn't expire at once.
    static func settingPin(_ pinned: Bool, at index: Int, in items: [ClipboardItem],
                           now: Date = Date()) -> [ClipboardItem] {
        var items = items
        var item = items.remove(at: index)
        item.pinned = pinned
        if !pinned { item.date = now }
        items.insert(item, at: pinned ? 0 : items.firstIndex { !$0.pinned } ?? items.count)
        return pruned(items, now: now)
    }

    /// Pinned items, then the recent ones not yet expired, up to `limit`.
    static func pruned(_ items: [ClipboardItem], now: Date = Date()) -> [ClipboardItem] {
        items.filter(\.pinned)
            + items.filter { !$0.pinned && now.timeIntervalSince($0.date) < maxAge }.prefix(limit)
    }

    /// A verification code (4 to 8 digits), which is only good once.
    static func looksLikeCode(_ text: String) -> Bool {
        (4...8).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
