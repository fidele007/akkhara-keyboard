import Foundation

/// The frozen experimental gate. Suggestions never modify their source text.
nonisolated enum DictationReviewGate {
    struct Suggestion: Equatable {
        var range: NSRange
        var replacement: String
    }
    struct Edit {
        var source: Range<Int>
        var target: Range<Int>
    }
    private static let ignored = try! NSRegularExpression(pattern: "[\\s\\u200b\\u200c\\u200d\\ufeff\\u17d4\\u17d5\\u17d6\\u17d8\\u17d9\\u17da!-/:-@\\[-`{-~«»“”‘’…–—]")
    static func clean(_ text: String) -> String {
        ignored.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: text.utf16.count), withTemplate: "")
    }

    /// Identical tie order to the offline experiment: match, replace, delete, insert.
    static func edits(_ source: [Unicode.Scalar], _ target: [Unicode.Scalar]) -> [Edit] {
        let n = source.count, m = target.count
        var costs = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { costs[i][0] = i }; for j in 0...m { costs[0][j] = j }
        if n > 0, m > 0 {
            for i in 1...n { for j in 1...m {
                costs[i][j] = min(costs[i - 1][j - 1] + (source[i - 1] == target[j - 1] ? 0 : 1),
                                  costs[i - 1][j] + 1, costs[i][j - 1] + 1)
            } }
        }
        var i = n, j = m, output: [Edit] = []
        while i > 0 || j > 0 {
            if i > 0, j > 0, source[i - 1] == target[j - 1], costs[i][j] == costs[i - 1][j - 1] {
                i -= 1; j -= 1
            } else if i > 0, j > 0, costs[i][j] == costs[i - 1][j - 1] + 1 {
                output.append(Edit(source: i - 1..<i, target: j - 1..<j)); i -= 1; j -= 1
            } else if i > 0, costs[i][j] == costs[i - 1][j] + 1 {
                output.append(Edit(source: i - 1..<i, target: j..<j)); i -= 1
            } else {
                output.append(Edit(source: i..<i, target: j - 1..<j)); j -= 1
            }
        }
        return output.reversed()
    }

    static func suggestions(_ evidence: DictationReviewEvidence, words: [NSRange],
                            neural: [Double]) -> [Suggestion] {
        let ns = evidence.text as NSString, candidates = evidence.candidates
        guard !words.isEmpty, candidates.count == neural.count, candidates.count <= 32,
              evidence.start >= 0, evidence.start <= Int.max - ns.length,
              evidence.text.unicodeScalars.count <= 1000,
              candidates.allSatisfy({ $0.acoustic.isFinite && $0.text.unicodeScalars.count <= 1000 }),
              neural.allSatisfy(\.isFinite),
              let original = candidates.firstIndex(where: { $0.text == evidence.text }) else { return [] }
        let source = Array(clean(evidence.text).unicodeScalars)
        var positions: [Int] = [], utf16 = 0
        for scalar in evidence.text.unicodeScalars {
            if !clean(String(scalar)).isEmpty { positions.append(utf16) }
            utf16 += scalar.utf16.count
        }
        positions.append(utf16)
        guard words.allSatisfy({ $0.location >= 0 && $0.length > 0 && NSMaxRange($0) <= ns.length }),
              evidence.tokens.allSatisfy({ $0.location >= 0 && $0.location <= ns.length && $0.length > 0 && $0.length <= ns.length - $0.location
                  && $0.probability.isFinite && (0...1).contains($0.probability) }) else { return [] }
        let uncertain = words.map { word -> Bool in
            let overlapping = evidence.tokens.filter { NSIntersectionRange(word, NSRange(location: $0.location, length: $0.length)).length > 0 }
            return overlapping.map(\.probability).min().map { $0 <= 0.5582651074261096 } ?? false
        }
        // Word coverage in cleaned-scalar coordinates, including boundary neighbors.
        let scalarWords = words.map { word -> Range<Int> in
            let start = positions.firstIndex(where: { $0 >= word.location }) ?? source.count
            let end = positions.firstIndex(where: { $0 >= NSMaxRange(word) }) ?? source.count
            return start..<end
        }
        func touched(_ changes: [Edit]) -> Set<Int>? {
            var found = Set<Int>()
            for change in changes {
                let hits = words.indices.filter { i in
                    let span = scalarWords[i], at = change.source.lowerBound
                    return change.source.isEmpty ? span.lowerBound <= at && at <= span.upperBound
                        : span.lowerBound < change.source.upperBound && at < span.upperBound
                }
                if hits.isEmpty { return nil }
                found.formUnion(hits)
            }
            return found
        }
        func digits(_ s: String) -> [String] {
            let regex = try! NSRegularExpression(pattern: "\\d+")
            return regex.matches(in: s, range: NSRange(location: 0, length: s.utf16.count)).map { (s as NSString).substring(with: $0.range) }
        }
        var changes: [Int: [Edit]] = [:], affected: [Int: Set<Int>] = [:]
        var groups: [String: Int] = [:]
        func score(_ i: Int) -> Double { candidates[i].acoustic + 0.3 * neural[i] - 0.5 * Double(changes[i]?.count ?? 0) }
        for i in candidates.indices where i != original {
            let target = clean(candidates[i].text)
            if target == String(String.UnicodeScalarView(source)) { continue }
            let edits = edits(source, Array(target.unicodeScalars))
            guard (1...2).contains(edits.count), digits(candidates[i].text) == digits(evidence.text),
                  let hit = touched(edits), !hit.isEmpty, hit.allSatisfy({ uncertain[$0] }),
                  (candidates[original].acoustic - candidates[i].acoustic) / Double(edits.count) <= 4 else { continue }
            changes[i] = edits; affected[i] = hit
            if let old = groups[target], score(old) >= score(i) { continue }
            groups[target] = i
        }
        let alternatives = groups.values.sorted()
        guard alternatives.count >= 2,
              let best = alternatives.max(by: { score($0) < score($1) }), score(best) > score(original),
              neural[best] - neural[original] >= 8,
              let runner = alternatives.filter({ $0 != best }).map({ neural[$0] }).max(),
              neural[best] - runner >= 2 else { return [] }
        let selected = affected[best]!.sorted(), target = Array(clean(candidates[best].text).unicodeScalars)
        // Adjacent affected words form one chip; separated words remain individually actionable.
        var ranges: [NSRange] = []
        for i in selected {
            if let previous = selected.firstIndex(of: i), previous > 0, selected[previous - 1] == i - 1 {
                ranges[ranges.count - 1] = NSUnionRange(ranges.last!, words[i])
            } else { ranges.append(words[i]) }
        }
        return ranges.compactMap { range in
            // Corelibs Foundation may expand an NSString replacement inside a
            // Khmer grapheme to its whole Character. Apply the aligned edits
            // to UTF-16 units explicitly on BOTH platforms, preserving the base
            // consonant when only its vowel/mark is being replaced.
            let originalUnits = Array(evidence.text.utf16)[range.location..<NSMaxRange(range)]
            var units = Array(originalUnits)
            for edit in changes[best]!.reversed() {
                let start = positions[edit.source.lowerBound]
                let end = edit.source.isEmpty ? start : positions[edit.source.upperBound - 1] + source[edit.source.upperBound - 1].utf16.count
                guard start >= range.location, end <= NSMaxRange(range) else { continue }
                let local = NSRange(location: start - range.location, length: end - start)
                let changed = String(String.UnicodeScalarView(target[edit.target]))
                units.replaceSubrange(local.location..<NSMaxRange(local), with: changed.utf16)
            }
            let replacement = String(decoding: units, as: UTF16.self)
            guard replacement != String(decoding: originalUnits, as: UTF16.self) else { return nil }
            return Suggestion(range: NSRange(location: evidence.start + range.location, length: range.length), replacement: replacement)
        }
    }
}
