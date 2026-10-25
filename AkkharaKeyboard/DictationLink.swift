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
    enum Command: String { case start, finish, cancel, end }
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

    /// The finished text for the keyboard to insert, once (it keeps the id of the last it took).
    static func deliver(_ text: String) {
        write("dictation_result", ["id": UUID().uuidString, "text": text, "at": Date().timeIntervalSince1970])
        log("A", "delivered \(text.count) chars")
        state = .ready
    }

    static func takeResult() -> String? {
        guard let result = read("dictation_result") as? [String: Any],
              let id = result["id"] as? String, let text = result["text"] as? String,
              let at = result["at"] as? Double, Date().timeIntervalSince1970 - at < 120,
              read("dictation_consumed") as? String != id else { return nil }
        write("dictation_consumed", id)
        return text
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
