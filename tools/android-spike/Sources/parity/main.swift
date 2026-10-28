#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import SQLite3

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let start = Date()
let fixture = root.appendingPathComponent("KhmerAutocorrectParity.json")
let database = root.appendingPathComponent("akkhara.sqlite")
var db: OpaquePointer?
guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { fatalError("cannot open \(database.path)") }
defer { sqlite3_close(db) }

var grams: [Int32: [String: Int]] = [1: [:], 2: [:], 3: [:]]
var stmt: OpaquePointer?
sqlite3_prepare_v2(db, "SELECT keyword, count, gram FROM ngram WHERE lang = 0", -1, &stmt, nil)
while sqlite3_step(stmt) == SQLITE_ROW {
    guard let keyword = sqlite3_column_text(stmt, 0).map({ String(cString: $0) }) else { continue }
    grams[sqlite3_column_int(stmt, 2), default: [:]][keyword] = Int(sqlite3_column_int(stmt, 1))
}
sqlite3_finalize(stmt)
let words = grams[1, default: [:]].keys.filter { $0 != "<s>" }
let tree = BKTree()
for word in words { tree.add(word, other: "") }
// As AkkharaCorrector: KhmerWords.txt joins the known spellings.
let extra = try String(contentsOf: root.appendingPathComponent("KhmerWords.txt"),
                       encoding: .utf8).split(separator: "\n").map(String.init)
let folded = Set((words + extra).map(KhmerAutocorrect.fold))
let slips = KhmerAutocorrect.SlipModel(
    tsv: try String(contentsOf: root.appendingPathComponent("KhmerSlips.tsv"), encoding: .utf8),
    table: Levenshtein.defaultTable)
let maxWordScalars = min(words.map { $0.unicodeScalars.count }.max() ?? 1, 24)

struct Case: Decodable {
    let run, prevOne, prevTwo: String
    /// The segmentations of the mend windows, and of the mended run.
    let windows: [String: [[Segment]]]
    let segments: [[Segment]]
    let corrected: String
    /// As corrected while typing (correctRun settled), the last
    /// segment being the word typed.
    let settledCorrected: String
    enum Segment: Decodable {
        case text(String), unknown(Bool)
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let flag = try? value.decode(Bool.self) { self = .unknown(flag) }
            else { self = .text(try value.decode(String.self)) }
        }
    }
}
let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: fixture))
precondition(cases.count > 100)
var mismatches = 0
func decode(_ pairs: [[Case.Segment]]) -> [KhmerAutocorrect.Segment] {
    pairs.map { pair in
        guard case .text(let text) = pair[0], case .unknown(let unknown) = pair[1] else {
            fatalError("malformed fixture segment")
        }
        return KhmerAutocorrect.Segment(text: text, isUnknown: unknown)
    }
}
for c in cases {
    let mended = KhmerAutocorrect.mend(c.run) { window in
        guard let pairs = c.windows[window] else {
            print("\(c.run): mend looked at \(window), which the script didn't")
            return []
        }
        return decode(pairs)
    }
    for (settled, expected) in [(false, c.corrected), (true, c.settledCorrected)] {
        let (standard, segments) = KhmerAutocorrect.standardize(run: mended, segments: decode(c.segments),
                                                                settled: settled)
        let result = KhmerAutocorrect.correctRun(run: standard, segments: segments, settled: settled,
                                                 slips: slips, isKept: { _ in false }) { prefix, segments, next in
            KhmerAutocorrect.analyze(
                run: prefix, segments: segments, prevOne: c.prevOne, prevTwo: c.prevTwo, next: next,
                maxWordScalars: maxWordScalars,
                isVariantOfKnown: { folded.contains($0) },
                search: { query in
                    tree.search(Array(query.unicodeScalars), tolerance: KhmerAutocorrect.searchTolerance)
                        .map { ($0.word, $0.distance) }
                },
                ngramCounts: { keys, gram in
                    let table = grams[gram, default: [:]]
                    return Dictionary(uniqueKeysWithValues: keys.compactMap { key in table[key].map { (key, $0) } })
                })
        }
        let scalars = Array(standard.unicodeScalars)
        let corrected = result.map {
            String(String.UnicodeScalarView(scalars.dropLast($0.span.unicodeScalars.count))) + $0.correction
        } ?? standard
        if corrected != expected {
            mismatches += 1
            if mismatches <= 10 {
                print("\(c.run)\(settled ? " (as you type)" : ""): expected \(expected), got \(corrected)")
            }
        }
    }
}
print("parity: \(mismatches) mismatches of \(cases.count * 2) checks in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
exit(mismatches == 0 ? 0 : 1)
