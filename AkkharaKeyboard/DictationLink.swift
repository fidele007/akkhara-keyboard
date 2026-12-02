//
//  DictationLink.swift
//  AkkharaKeyboard
//
//  The channel between the keyboard and the app's dictation session. The app
//  holds the microphone in the background (a keyboard can't record); the
//  keyboard sends commands and shows the state. Commands and state travel
//  through the App Group, each change announced by a Darwin notification.
//
//  NOTE: an identical copy lives in AkkharaKeyboardExtension/DictationLink.swift
//  (each target's synchronized folder needs its own file) — keep them in sync.
//

import Foundation

enum DictationLink {
    enum Command: String { case start, finish, cancel, end, language }
    enum State: String { case off, ready, listening, processing }

    static let commandNotification = "com.forcefidele.akkhara-keyboard.dictation.command"
    static let stateNotification = "com.forcefidele.akkhara-keyboard.dictation.state"

    private static var defaults: UserDefaults? { SharedStore.defaults }
    private static func read(_ key: String) -> Any? { defaults?.synchronize(); return defaults?.object(forKey: key) }
    private static func write(_ key: String, _ value: Any?) { defaults?.set(value, forKey: key); defaults?.synchronize() }

    static func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }

    // MARK: Keyboard → app

    static func send(_ command: Command) {
        write("dictation_command", "\(command.rawValue):\(UUID().uuidString)")
        post(commandNotification)
    }

    /// The command waiting for the app, once: nil if it was already taken.
    static func takeCommand() -> Command? {
        guard let raw = read("dictation_command") as? String else { return nil }
        write("dictation_command", nil)
        return Command(rawValue: String(raw.prefix { $0 != ":" }))
    }

    // MARK: App → keyboard

    static var state: State {
        get { State(rawValue: read("dictation_state") as? String ?? "") ?? .off }
        set { write("dictation_state", newValue.rawValue); post(stateNotification) }
    }

    /// The text so far, shown while listening.
    static var partial: String {
        get { read("dictation_partial") as? String ?? "" }
        set { write("dictation_partial", newValue); post(stateNotification) }
    }

    /// The finished phrases of the dictation so far (the part of `partial` that will not change), joined by spaces.
    /// Not posted on its own: `partial` follows it.
    static var committed: String {
        get { read("dictation_committed") as? String ?? "" }
        set { write("dictation_committed", newValue) }
    }

    /// True while the app is still loading the voice model, so nothing can be heard yet.
    static var loading: Bool {
        get { read("dictation_loading") as? Bool ?? false }
        set { write("dictation_loading", newValue); post(stateNotification) }
    }

    /// How loud the voice is right now, 0...1, for the keyboard's moving bars. Written
    /// about 12 times a second while listening; no notification, the keyboard polls it.
    static var level: Double {
        get { read("dictation_level") as? Double ?? 0 }
        set { write("dictation_level", newValue) }
    }

    /// Written every second while the app holds the microphone: a session the
    /// app was killed in the middle of must not look alive.
    static var heartbeat: Date? {
        get { (read("dictation_heartbeat") as? Double).map { Date(timeIntervalSince1970: $0) } }
        set { write("dictation_heartbeat", newValue?.timeIntervalSince1970) }
    }
    static var isAlive: Bool { state != .off && (heartbeat.map { Date().timeIntervalSince($0) < 4 } ?? false) }

    /// The app the keyboard was typing in when its mic opened Akkhara, for the app to go back to:
    /// since iOS 26.4 only the keyboard can still find it out.
    static var host: (bundle: String, at: Date)? {
        get {
            guard let bundle = read("dictation_host") as? String, let at = read("dictation_host_at") as? Double else { return nil }
            return (bundle, Date(timeIntervalSince1970: at))
        }
        set { write("dictation_host", newValue?.bundle); write("dictation_host_at", newValue?.at.timeIntervalSince1970) }
    }

    /// A character of dictated text the voice model gave under even odds, and what it nearly
    /// wrote there instead ("" when that wasn't a whole character).
    struct Unsure: Equatable {
        var range: NSRange
        var instead: String
    }

    /// The finished text for the keyboard to insert, once (it keeps the id of the last it took).
    /// `phraseEnds`, when the phrases' audio is kept for donation: where each phrase of the text ends
    /// (the next starts after a space). Returns the id, which the keyboard's `sendInserted` answers with.
    @discardableResult
    static func deliver(_ text: String, unsure: [Unsure] = [], phraseEnds: [Int] = [], reviewEvidence: [DictationReviewEvidence] = []) -> String {
        let id = UUID().uuidString.lowercased()
        let spots = unsure.map { [$0.range.location, $0.range.length, $0.instead] as [Any] }
        write("dictation_result", ["id": id, "text": text, "unsure": spots, "phraseEnds": phraseEnds, "reviewEvidence": (try? JSONEncoder().encode(Array(reviewEvidence.prefix(32)))) ?? Data(), "at": Date().timeIntervalSince1970])
        log("A", "delivered \(text.count) chars, \(unsure.count) unsure, \(phraseEnds.count) phrases kept")
        state = .ready
        return id
    }

    static func takeResult() -> (id: String, text: String, unsure: [Unsure], phraseEnds: [Int], reviewEvidence: [DictationReviewEvidence])? {
        guard let result = read("dictation_result") as? [String: Any],
              let id = result["id"] as? String, let text = result["text"] as? String,
              let at = result["at"] as? Double, Date().timeIntervalSince1970 - at < 120,
              read("dictation_consumed") as? String != id else { return nil }
        write("dictation_consumed", id)
        let length = (text as NSString).length
        let unsure = (result["unsure"] as? [[Any]] ?? []).compactMap { spot -> Unsure? in
            guard spot.count == 3, let location = spot[0] as? Int, let count = spot[1] as? Int, let instead = spot[2] as? String,
                  location >= 0, count > 0, location + count <= length else { return nil }
            return Unsure(range: NSRange(location: location, length: count), instead: instead)
        }
        let ends = result["phraseEnds"] as? [Int] ?? []
        let data = result["reviewEvidence"] as? Data ?? Data()
        let evidence = data.count <= 524_288 ? (try? JSONDecoder().decode([DictationReviewEvidence].self, from: data)) ?? [] : []
        return (id, text, unsure, ends.last == length ? ends : [], Array(evidence.prefix(32)))
    }

    // MARK: Keyboard → app, for donation

    /// The text of each phrase of dictation `id` as it went in, after the review's fixes.
    static func sendInserted(_ id: String, phrases: [String]) {
        write("dictation_inserted", ["id": id, "phrases": phrases])
        post(commandNotification)
    }

    static func takeInserted() -> (id: String, phrases: [String])? {
        guard let inserted = read("dictation_inserted") as? [String: Any], let id = inserted["id"] as? String,
              let phrases = inserted["phrases"] as? [String] else { return nil }
        write("dictation_inserted", nil)
        return (id, phrases)
    }

    /// Selects corrected phrases for donation. iOS can withdraw the host's context as the
    /// keyboard disappears; in that case only corrections already confirmed in review are known.
    /// An available but empty context means the text was removed, so nothing is donated.
    static func donationPhrases(_ phrases: [String], fixed: Set<Int>, context: String?) -> [String] {
        guard let context else {
            return phrases.enumerated().map { fixed.contains($0.offset) ? $0.element : "" }
        }
        let found = edited(phrases, in: context)
        return zip(phrases, found).enumerated().map { index, pair in
            let (inserted, now) = pair
            guard let now else { return "" }
            return now != inserted || fixed.contains(index) ? now : ""
        }
    }

    /// Splits `text` at `phraseEnds` (each phrase is followed by a space).
    static func phrases(of text: String, ends: [Int]) -> [String] {
        let ns = text as NSString
        var start = 0
        return ends.map { end in
            defer { start = end + 1 }
            guard start <= end, end <= ns.length else { return "" }
            return ns.substring(with: NSRange(location: start, length: end - start))
        }
    }

    /// What became of each inserted phrase in `context` (the text around the cursor once you've moved on):
    /// its text there, unchanged or fixed in up to a third of its characters, or nil when it's gone or
    /// reworded beyond that (a change of mind, not a correction of what was heard).
    static func edited(_ phrases: [String], in context: String) -> [String?] {
        let text = Array(context.unicodeScalars)
        return phrases.map { phrase in
            let pattern = Array(phrase.unicodeScalars)
            guard !pattern.isEmpty, !text.isEmpty else { return nil }
            // Approximate substring match: cost[j] is the edit distance from the phrase so far to the
            // best span of the context ending at j, which starts at start[j].
            // ponytail: span edges can be off by a changed letter or two; clips are checked on /admin.
            var cost = Array(repeating: 0, count: text.count + 1), start = Array(0...text.count)
            for p in pattern {
                var diagonal = (cost[0], start[0])
                cost[0] += 1
                for j in 1...text.count {
                    var best = (diagonal.0 + (text[j - 1] == p ? 0 : 1), diagonal.1)
                    diagonal = (cost[j], start[j])
                    if cost[j] + 1 < best.0 { best = (cost[j] + 1, start[j]) }
                    if cost[j - 1] + 1 < best.0 { best = (cost[j - 1] + 1, start[j - 1]) }
                    (cost[j], start[j]) = best
                }
            }
            var end = cost.indices.min { cost[$0] < cost[$1] }!, from = start[end], edits = cost[end]
            // A word typed on at either end (a name completed) still belongs to the phrase, which runs
            // between spaces or punctuation: the cheapest match stops short of it.
            let gap = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
            while end < text.count, !gap.contains(text[end]) { end += 1; edits += 1 }
            while from > 0, !gap.contains(text[from - 1]) { from -= 1; edits += 1 }
            guard edits <= pattern.count / 3 else { return nil }
            return String(String.UnicodeScalarView(text[from..<end]))
        }
    }


    // MARK: Log

    /// A shared trace of both sides (app "A", keyboard "K") for finding why dictated text
    /// doesn't land: read in the app under About › Dictation log.
    private static var logURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID)?
            .appendingPathComponent("dictation-log.txt")
    }

    private static let logClock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func log(_ side: String, _ message: String) {
        guard let url = logURL else { return }
        let stamp = logClock.string(from: Date())
        let line = Data("\(stamp) \(side) \(message)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            if let size = try? handle.seekToEnd(), size > 60_000 { try? handle.truncate(atOffset: 0) }
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: url)
        }
    }

    static func readLog() -> String { logURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }
    static func clearLog() { if let url = logURL { try? FileManager.default.removeItem(at: url) } }
}

/// Runs `handler` on the main queue when the Darwin notification `name` arrives.
final class DarwinObserver {
    private let handler: () -> Void
    private let name: CFString

    init(_ name: String, _ handler: @escaping () -> Void) {
        self.handler = handler
        self.name = name as CFString
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let me = Unmanaged<DarwinObserver>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async { me.handler() }
            }, self.name, nil, .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           Unmanaged.passUnretained(self).toOpaque(), CFNotificationName(name), nil)
    }
}
