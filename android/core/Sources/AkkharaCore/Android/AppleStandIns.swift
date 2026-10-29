//
//  AppleStandIns.swift
//  AkkharaCore (Android)
//
//  What the shared engine calls on iOS that Android has no counterpart for
//  yet, standing in with "nothing there": no system spell checker, no
//  signposts, and no Core ML word segmenter (MLWordSegmenter). The language
//  models run without Core ML (LSTMStep).
//

import Foundation

/// CoreGraphics' vector, which Foundation leaves out off Apple platforms.
struct CGVector: Equatable {
    var dx: CGFloat
    var dy: CGFloat
    static let zero = CGVector(dx: 0, dy: 0)
}

enum UITextAutocapitalizationType {
    case none, words, sentences, allCharacters
}

/// The system spell checker: Android's is a separate service, not used yet.
final class UITextChecker {
    static let availableLanguages: [String] = []
    static func learnWord(_ word: String) {}
    static func unlearnWord(_ word: String) {}
    static func hasLearnedWord(_ word: String) -> Bool { false }

    func completions(forPartialWordRange range: NSRange, in string: String, language: String) -> [String]? { nil }
    func guesses(forWordRange range: NSRange, in string: String, language: String) -> [String]? { nil }
    func rangeOfMisspelledWord(in string: String, range: NSRange, startingAt startingOffset: Int,
                               wrap: Bool, language: String) -> NSRange {
        NSRange(location: NSNotFound, length: 0)
    }
}

/// The host's shortcuts and contact names: Android doesn't hand them to keyboards.
final class UILexicon {
    struct Entry {
        let userInput: String
        let documentText: String
    }
    let entries: [Entry] = []
}

/// os.OSSignposter, for Instruments only.
let typingSignposter = Signposter()

struct Signposter {
    struct Interval {}

    func withIntervalSignpost<T>(_ name: StaticString, _ message: String = "", _ body: () throws -> T) rethrows -> T {
        try body()
    }
    func beginInterval(_ name: StaticString, _ message: String = "") -> Interval { Interval() }
    func endInterval(_ name: StaticString, _ interval: Interval) {}
}

/// The Core ML word segmenter: the dictionary segmenter alone on Android.
final class MLWordSegmenter {
    init?() { return nil }
    func segment(_ run: String) -> [String]? { nil }
}

enum DictationLink {
    struct Unsure: Equatable {
        var range: NSRange
        var instead: String
    }
}

/// The model that judges a correctly spelled word against its sentence.

/// UserDefaults over a JSON file in the app's files directory. Foundation's
/// own crashes off Apple platforms when given a Swift array (CF bridging).
/// Holds the few kinds the engine stores: Data, [String], [String: String], Int.
final class UserDefaults: @unchecked Sendable {
    static let standard = UserDefaults()

    private let lock = NSLock()
    private lazy var url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"] ?? "/")
        .appendingPathComponent("defaults.json")
    private lazy var values: [String: Any] = {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }()

    private func value(_ key: String) -> Any? { lock.withLock { values[key] } }

    func data(forKey key: String) -> Data? {
        (value(key) as? [String: String])?["base64"].flatMap { Data(base64Encoded: $0) }
    }
    func stringArray(forKey key: String) -> [String]? { value(key) as? [String] }
    func dictionary(forKey key: String) -> [String: Any]? {
        guard let dict = value(key) as? [String: Any], dict["base64"] == nil else { return nil }
        return dict
    }
    func integer(forKey key: String) -> Int { value(key) as? Int ?? 0 }

    func set(_ value: Any?, forKey key: String) {
        let stored: Any? = switch value {
        case let data as Data: ["base64": data.base64EncodedString()]
        default: value
        }
        lock.withLock {
            values[key] = stored
            // ponytail: rewrites the whole file per change; it holds a few small keys.
            if let data = try? JSONSerialization.data(withJSONObject: values) { try? data.write(to: url, options: .atomic) }
        }
    }
    func removeObject(forKey key: String) { set(nil, forKey: key) }
}
