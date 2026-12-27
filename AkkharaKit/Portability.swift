//
//  Portability.swift
//  AkkharaKit
//
//  What the engine needs beyond FoundationEssentials, the part of Foundation
//  it gets on Android (full Foundation adds ~45 MB of ICU there). On Apple
//  platforms Foundation supplies NSLock, CGFloat and String(localized:) itself.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
#if canImport(Android)
@_exported import Android   // pow, log, exit, pthread
#endif

extension String {
    /// `target` replaced scalar by scalar, as NSString's literal search does:
    /// Khmer signs join the letter before them into one Character, so a
    /// Character-wise search (String.replacing) misses them.
    func replacingScalars(_ target: String, with replacement: String) -> String {
        let source = Array(unicodeScalars), target = Array(target.unicodeScalars)
        // Most words hold none of what's replaced. (The stdlib's generic        // replacing is ~7x slower than NSString's; this matches it.)
        guard let first = target.first, source.contains(first) else { return self }
        var result = String.UnicodeScalarView()
        var i = 0
        while i < source.count {
            if source[i] == first, source[i...].starts(with: target) {
                result.append(contentsOf: replacement.unicodeScalars)
                i += target.count
            } else {
                result.append(source[i])
                i += 1
            }
        }
        return String(result)
    }
}

/// Where the engine's data files are (akkhara.sqlite, KhmerWords.txt…):
/// the app bundle on Apple platforms; on Android, the folder the app
/// unpacked them to (android/core's Engine start).
enum EngineResources {
    #if os(Android)
    static var directory = URL(fileURLWithPath: "/")

    static func url(forResource name: String, withExtension ext: String) -> URL? {
        let url = directory.appendingPathComponent("\(name).\(ext)")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    #else
    nonisolated static func url(forResource name: String, withExtension ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
    }
    #endif
}

#if !canImport(Darwin)
typealias CGFloat = Double

extension String {
    /// No String Catalogs off Apple platforms: the Android UI owns its text.
    init(localized value: String) { self = value }
}

final class NSLock: @unchecked Sendable {
    private let mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)

    init() { pthread_mutex_init(mutex, nil) }
    deinit {
        pthread_mutex_destroy(mutex)
        mutex.deallocate()
    }

    func lock() { pthread_mutex_lock(mutex) }
    func unlock() { pthread_mutex_unlock(mutex) }

    func withLock<R>(_ body: () throws -> R) rethrows -> R {
        lock()
        defer { unlock() }
        return try body()
    }
}
#endif
