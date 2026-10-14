//
//  TypingLog.swift
//  AkkharaKit
//
//  What the user did with the keyboard's corrections, for improving the
//  model: each applied auto-correction, each one undone or declined, and
//  each correction picked from the bar, with only the text around it (the
//  run as typed and the two words before) and, for a roman word turned
//  Khmer, the Khmer candidates the bar showed. Off unless the user turns on
//  "Record corrections"; kept on the device, in the App Group container,
//  until exported from Settings or deleted. One JSON object per line, read
//  by tools/khmer_ngrams/import_typing_log.py.
//

import Foundation

enum TypingLog {
    struct Event: Codable, Equatable {
        enum Kind: String, Codable {
            /// The keyboard replaced `typed` with `correction` (on space, or
            /// as you type when `asYouType`).
            case applied
            /// The user put `typed` back over `correction`.
            case undone
            /// The user picked `typed`, the text as typed, over the
            /// `correction` the bar offered.
            case declined
            /// The user picked `correction` from the bar for `typed`, a word
            /// they had misspelled.
            case picked
        }
        var kind: Kind
        /// ISO 8601.
        var time: String
        /// "km", "en", "fr", or "roman" for a roman word turned Khmer.
        var language: String
        /// The text replaced and its replacement.
        var typed: String
        var correction: String
        /// The run as typed (for Khmer, the spaceless run the correction is
        /// in; else the word), and the two words before it.
        var run: String
        var prevOne: String
        var prevTwo: String
        var asYouType = false
        /// The Khmer candidates the bar showed (roman → Khmer), and where
        /// `correction` was among them: 0 when it was the first.
        var offered: [String]? = nil
        var rank: Int? = nil
    }

    /// The log grows to this, then keeps its newer half.
    static let maxBytes = 4_000_000

    /// Append `event` to the log at `url`.
    static func append(_ event: Event, to url: URL) {
        guard var line = try? JSONEncoder().encode(event) else { return }
        line.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            guard let end = try? handle.seekToEnd() else { return }
            if end + UInt64(line.count) > UInt64(maxBytes) {
                try? handle.close()
                trim(url, adding: line)
                return
            }
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: url, options: .atomic)
        }
    }

    /// The newer half of the log, plus `line`.
    private static func trim(_ url: URL, adding line: Data) {
        guard let data = try? Data(contentsOf: url) else { return }
        var kept = data.suffix(maxBytes / 2)
        if let newline = kept.firstIndex(of: 0x0A) { kept = kept[(newline + 1)...] }
        try? (Data(kept) + line).write(to: url, options: .atomic)
    }

    /// Every event in the log at `url`, oldest first.
    static func events(at url: URL) -> [Event] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(Event.self, from: Data($0)) }
    }

    static func now() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}
