//
//  SwipeLog.swift
//  AkkharaKit
//
//  What each multi-finger swipe looked like and how it was decoded, for
//  tuning SwipeDecoder.scoredStrokes on real input instead of the benchmark's
//  simulated fingers: every finger's stroke (position and time), the taps,
//  how the fingers were combined, the words the decoder returned, and which
//  runner-up the user picked from the bar afterwards.
//
//  Holds the text the user swiped, so it follows TypingLog's rules: off unless
//  the user turns it on in Developer settings, never written for a secure,
//  URL, email or number field, kept on the device until exported or deleted.
//  One JSON object per line.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

enum SwipeLog {
    struct Event: Codable, Equatable {
        enum Kind: String, Codable {
            /// A swipe was decoded.
            case decoded
            /// The user picked `picked` (the runner-up at `rank` of `words`) in place of the swiped word.
            case picked
        }
        var kind: Kind
        /// Links a `picked` event to its `decoded` one.
        var id: String
        /// ISO 8601.
        var time: String
        var language: String?
        var page: String?
        /// "strokes": each finger decoded on its own. "merged": the strokes (or
        /// the fingers' alternating moves, see `turns`) combined into one path.
        var mode: String?
        /// Fingers that touched the keys for this word, tapping ones included.
        var fingers: Int?
        /// The fingers landed together and took turns (their moves interleave in time).
        var turns: Bool?
        /// The keyboard view's size, and one key's width, in the same points as the strokes.
        var board: [Double]?
        var pitch: Double?
        /// Per finger: [x, y, seconds since the first finger landed].
        var strokes: [[[Double]]]?
        /// The one path the decoder saw when `mode` is "merged", same units.
        var path: [[Double]]?
        /// Fingers that only tapped: [x, y, seconds].
        var taps: [[Double]]?
        /// The decoder's answer, best first.
        var words: [String]?
        var picked: String?
        var rank: Int?
        /// "nintype" when the Nintype engine decoded; then what it read, to replay the decode exactly:
        var engine: String?
        /// Every touch it decoded (an earlier stroke of the same word included): [x, y, seconds].
        var touches: [[[Double]]]?
        /// Letter key centres in decoder order, same points.
        var keys: [[Double]]?
        /// NintypeDecoder density and uiScale ("Nintype touches" uses Nintype's own units).
        var density: Double?
        var uiScale: Double?
        /// Letters already in the word that the swipe continues, and the autospace delay.
        var prefix: String?
        var gap: Double?
        /// Milliseconds from the lift to the words being ready (iOS: queue wait included; Android: the decode).
        var ms: Double?
    }

    /// What the Nintype engine read for a decode (see Event.engine).
    struct NintypeInput {
        var touches: [SwipeStroke]
        var keys: [CGPoint]
        var density: CGFloat
        var uiScale: CGFloat
        var prefix: String
        var gap: Double
        var ms: Double
    }

    /// The log grows to this, then keeps its newer half.
    static let maxBytes = 3_000_000

    static func now() -> String { ISO8601DateFormatter().string(from: Date()) }

    /// A short random id, enough to pair a pick with its decode.
    static func newID() -> String { String(UUID().uuidString.prefix(8)) }

    /// Positions to 0.1 point and times to the millisecond: enough to replay a decode.
    private static func round(_ value: Double, _ places: Double) -> Double {
        (value * places).rounded() / places
    }

    static func points(_ points: [CGPoint], times: [Double], origin: Double) -> [[Double]] {
        zip(points, times).map { [round(Double($0.x), 10), round(Double($0.y), 10), round($1 - origin, 1000)] }
    }

    /// The decode of a swipe that more than one finger took part in.
    static func decoded(id: String, language: String, page: String, board: CGSize, pitch: CGFloat,
                        strokes: [SwipeStroke], path: [CGPoint], pathTimes: [Double], taps: [SwipeStroke],
                        fingers: Int, turns: Bool, words: [String], nintype: NintypeInput? = nil) -> Event {
        let origin = (strokes.compactMap { $0.times.first } + (pathTimes.first.map { [$0] } ?? [])
                      + taps.compactMap { $0.times.first } + (nintype?.touches.compactMap { $0.times.first } ?? [])).min() ?? 0
        var event = Event(kind: .decoded, id: id, time: now())
        event.language = language
        event.page = page
        event.mode = strokes.isEmpty ? "merged" : "strokes"
        event.fingers = fingers
        event.turns = turns
        event.board = [round(Double(board.width), 10), round(Double(board.height), 10)]
        event.pitch = round(Double(pitch), 10)
        if strokes.isEmpty {
            event.path = points(path, times: pathTimes, origin: origin)
        } else {
            event.strokes = strokes.map { points($0.points, times: $0.times, origin: origin) }
        }
        event.taps = taps.map { points($0.points, times: $0.times, origin: origin) }.flatMap { $0 }
        event.words = words
        if let n = nintype {
            event.engine = "nintype"
            event.touches = n.touches.map { points($0.points, times: $0.times, origin: origin) }
            event.keys = n.keys.map { [round(Double($0.x), 10), round(Double($0.y), 10)] }
            event.density = Double(n.density)
            event.uiScale = Double(n.uiScale)
            event.prefix = n.prefix
            event.gap = round(n.gap, 1000)
            event.ms = round(n.ms, 10)
        }
        return event
    }

    // MARK: - Storage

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

    static func events(at url: URL) -> [Event] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(Event.self, from: Data($0)) }
    }
}
