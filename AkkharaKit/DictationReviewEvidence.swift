import Foundation

/// Audio-supported readings for one phrase. Offsets are UTF-16, relative to `text`;
/// `start` locates the phrase in a joined transcript. Never contains audio.
nonisolated struct DictationReviewEvidence: Codable, Equatable {
    struct Token: Codable, Equatable {
        var location: Int
        var length: Int
        var probability: Double
    }
    struct Candidate: Codable, Equatable {
        var text: String
        var acoustic: Double
    }
    var start = 0
    var text: String
    var tokens: [Token]
    var candidates: [Candidate]
}

/// Shared CTC prefix beam for the opt-in review experiment, on iOS and Android.
/// Greedy remains the delivered transcript. Exact CTC forward scores the bounded
/// candidate list after prefix/frame pruning (16 prefixes, 12 frame tokens).
nonisolated enum DictationReviewBeam {
    private static let neg = -Double.infinity
    private static func add(_ a: Double, _ b: Double) -> Double {
        if a == neg { return b }; if b == neg { return a }
        let high = max(a, b)
        return high + log1p(exp(min(a, b) - high))
    }

    static func decode(_ logits: [Float], frames: Int, pieces: [String],
                       cancelled: () -> Bool = { false }) -> DictationReviewEvidence? {
        let v = pieces.count
        guard frames > 0, v > 1, frames <= 1600, logits.count == frames * v else { return nil }
        let allowed = pieces.enumerated().map { i, s in i == 0 || (!s.hasPrefix("<") && !s.unicodeScalars.contains {
            $0.isASCII && CharacterSet.letters.contains($0)
        }) }
        var lp = [Double](repeating: 0, count: logits.count)
        var greedy: [Int] = [], peaks: [Double] = [], previous = -1
        var beam: [[Int]: (blank: Double, nonblank: Double)] = [[]: (0, neg)]
        for t in 0..<frames {
            if t % 20 == 0, cancelled() { return nil }
            let offset = t * v
            var peak = -Double.infinity
            for i in 0..<v { peak = max(peak, Double(logits[offset + i])) }
            guard peak.isFinite else { return nil }
            var sum = 0.0
            for i in 0..<v { sum += exp(Double(logits[offset + i]) - peak) }
            let denominator = peak + log(sum)
            var top: [Int] = []
            for i in 0..<v {
                lp[offset + i] = Double(logits[offset + i]) - denominator
                guard allowed[i] else { continue }
                let at = top.firstIndex { logits[offset + i] > logits[offset + $0] } ?? top.count
                if at < 12 { top.insert(i, at: at); if top.count > 12 { top.removeLast() } }
            }
            guard let best = top.first else { return nil }
            if best != 0 {
                let probability = exp(lp[offset + best])
                if best == previous { peaks[peaks.count - 1] = max(peaks.last!, probability) }
                else { greedy.append(best); peaks.append(probability) }
            }
            previous = best
            var next: [[Int]: (blank: Double, nonblank: Double)] = [:]
            // Stable ordering makes tied beams reproducible across platforms.
            for prefix in beam.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                let state = beam[prefix]!, total = add(state.blank, state.nonblank)
                var same = next[prefix] ?? (neg, neg)
                same.blank = add(same.blank, total + lp[offset])
                next[prefix] = same
                for token in top where token != 0 {
                    let repeated = prefix.last == token
                    if repeated {
                        var unchanged = next[prefix] ?? (neg, neg)
                        unchanged.nonblank = add(unchanged.nonblank, state.nonblank + lp[offset + token])
                        next[prefix] = unchanged
                    }
                    let extended = prefix + [token]
                    var value = next[extended] ?? (neg, neg)
                    value.nonblank = add(value.nonblank, (repeated ? state.blank : total) + lp[offset + token])
                    next[extended] = value
                }
            }
            let keys = next.keys.sorted {
                let a = add(next[$0]!.blank, next[$0]!.nonblank), b = add(next[$1]!.blank, next[$1]!.nonblank)
                return a == b ? $0.lexicographicallyPrecedes($1) : a > b
            }.prefix(16)
            beam = Dictionary(uniqueKeysWithValues: keys.map { ($0, next[$0]!) })
        }
        var text = "", tokens: [DictationReviewEvidence.Token] = []
        for (id, p) in zip(greedy, peaks) {
            let piece = pieces[id]
            if piece == " " {
                if !text.isEmpty, !text.hasSuffix(" ") { text += " " }
            } else {
                tokens.append(.init(location: text.utf16.count, length: piece.utf16.count, probability: p))
                text += piece
            }
        }
        if text.hasSuffix(" ") { text.removeLast() }
        var sequences = Set(beam.keys); sequences.insert(greedy)
        var grouped: [String: Double] = [:]
        for sequence in sequences.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            if cancelled() { return nil }
            let candidate = sequence.map { pieces[$0] }.joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let acoustic = forward(lp, frames: frames, vocabulary: v, sequence: sequence)
            guard acoustic.isFinite else { continue }
            grouped[candidate] = add(grouped[candidate] ?? neg, acoustic)
        }
        return DictationReviewEvidence(text: text, tokens: tokens, candidates: grouped.keys.sorted().map {
            .init(text: $0, acoustic: grouped[$0]!)
        })
    }

    static func forward(_ lp: [Double], frames: Int, vocabulary: Int, sequence: [Int]) -> Double {
        var states = [Int](repeating: 0, count: sequence.count * 2 + 1)
        for (i, token) in sequence.enumerated() { states[2 * i + 1] = token }
        var previous = [Double](repeating: neg, count: states.count); previous[0] = 0
        for t in 0..<frames {
            var next = [Double](repeating: neg, count: states.count)
            for i in states.indices {
                var value = previous[i]
                if i > 0 { value = add(value, previous[i - 1]) }
                if i > 1, states[i] != 0, states[i] != states[i - 2] { value = add(value, previous[i - 2]) }
                next[i] = value + lp[t * vocabulary + states[i]]
            }
            previous = next
        }
        return states.count == 1 ? previous[0] : add(previous[previous.count - 1], previous[previous.count - 2])
    }
}
