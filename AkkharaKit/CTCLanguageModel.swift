import Foundation

/// Character 5-gram (Witten-Bell, interpolated) over Khmer text, read from ctc-char-lm.tsv
/// (akkhara-asr tools/khmer_asr/ctc_lm.py export). Built from the dictation training labels and
/// conversational corpora; `^` starts a line and `$` ends it. Characters are packed into 8-bit codes
/// so an n-gram is one UInt64: no String hashing, which would also fold canonically equivalent text.
nonisolated final class CTCCharLM: @unchecked Sendable {
    static let unknown: UInt8 = 255
    let order: Int
    private let codes: [UInt32: UInt8]
    private let counts: [UInt64: UInt32]
    private let totals: [UInt64: UInt32]
    private let types: [UInt64: UInt32]
    private let vocabulary: Double
    let start: UInt8, end: UInt8

    /// Loaded once on first dictation, on whichever thread asks first; nil when the file isn't bundled.
    static let shared: CTCCharLM? = {
        guard let url = EngineResources.url(forResource: "ctc-char-lm", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return CTCCharLM(text)
    }()

    /// An n-gram of up to 7 characters: its length in the top byte, the 8-bit codes below.
    @inline(__always) private static func key(_ codes: ArraySlice<UInt8>) -> UInt64 {
        var k: UInt64 = 0
        for c in codes { k = (k << 8) | UInt64(c) }
        return (UInt64(codes.count) << 56) | k
    }

    init?(_ text: String) {
        var codes: [UInt32: UInt8] = [:], counts: [UInt64: UInt32] = [:]
        var order = 5, unigrams = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tab = line.lastIndex(of: "\t"), let count = UInt32(line[line.index(after: tab)...]) else { continue }
            let gram = line[..<tab]
            if gram == "#order" { order = Int(count); continue }
            let scalars = gram.unicodeScalars.map(\.value)
            if scalars.count == 1 {  // unigrams come first: they define the codes
                guard unigrams < 254 else { return nil }
                codes[scalars[0]] = UInt8(unigrams); unigrams += 1
            }
            var packed: [UInt8] = []
            for s in scalars { packed.append(codes[s] ?? Self.unknown) }
            counts[Self.key(packed[...])] = count
        }
        guard let start = codes[0x5E], let end = codes[0x24], unigrams > 0 else { return nil }
        var totals: [UInt64: UInt32] = [:], types: [UInt64: UInt32] = [:]
        for (k, c) in counts {
            let context = Self.dropLast(k, Int(k >> 56))
            totals[context, default: 0] += c; types[context, default: 0] += 1
        }
        self.order = order; self.codes = codes; self.counts = counts; self.totals = totals; self.types = types
        self.vocabulary = Double(unigrams); self.start = start; self.end = end
    }

    /// The key of an n-gram without its last character.
    @inline(__always) private static func dropLast(_ k: UInt64, _ length: Int) -> UInt64 {
        let body = (k & 0x00FF_FFFF_FFFF_FFFF) >> 8
        return (UInt64(length - 1) << 56) | body
    }

    func code(_ scalar: Unicode.Scalar) -> UInt8 { codes[scalar.value] ?? Self.unknown }

    /// A decode's scratch: P(c | history) is memoised, as the beam asks for the same few contexts again and again.
    struct Scorer {
        let lm: CTCCharLM
        private struct Memo: Hashable { var history: UInt64; var next: UInt8 }
        private var cache: [Memo: Double] = [:]
        init(_ lm: CTCCharLM) { self.lm = lm }

        private mutating func p(_ history: ArraySlice<UInt8>, _ c: UInt8) -> Double {
            let h = CTCCharLM.key(history)
            let memo = Memo(history: h, next: c)
            if let v = cache[memo] { return v }
            let lower = history.isEmpty ? 1 / (lm.vocabulary + 1) : p(history.dropFirst(), c)
            var v = lower
            if let total = lm.totals[h] {
                let kinds = Double(lm.types[h] ?? 0)
                let n = Double(lm.counts[CTCCharLM.key(history + [c])] ?? 0)
                v = (n + kinds * lower) / (Double(total) + kinds)
            }
            cache[memo] = v
            return v
        }

        /// log P(next | history) for each character of `next`, summed; `history` starts with the start code.
        mutating func score(_ history: [UInt8], _ next: [UInt8]) -> Double {
            var h = history, total = 0.0
            for c in next {
                total += log(p(h.suffix(lm.order - 1), c)); h.append(c)
            }
            return total
        }

        mutating func ending(_ history: [UInt8]) -> Double { log(p(history.suffix(lm.order - 1), lm.end)) }
    }
}

/// CTC prefix beam search with the character LM added as each cluster is written. Settings tuned on FLEURS
/// dev (akkhara-asr ctc_lm.py tune): CER 11.50 → 10.43 on FLEURS test and 7.28 → 6.71 on own_voice3.
nonisolated enum CTCLMBeam {
    static let alpha = 0.3, beta = 0.5, width = 24, prune = -9.0, topK = 16
    private static let neg = -Double.infinity
    private static func add(_ a: Double, _ b: Double) -> Double {
        if a == neg { return b }; if b == neg { return a }
        let high = max(a, b)
        return high + log1p(exp(min(a, b) - high))
    }

    private struct State {
        var blank = neg, nonblank = neg
        var history: [UInt8]
        var peaks: [Float]
        var total: Double { CTCLMBeam.add(blank, nonblank) }
    }

    /// The best sequence as (cluster id, highest probability over the frames that wrote it). `allowed[i]` is false
    /// for clusters never written (Latin, specials); id 0 is the CTC blank. nil when cancelled or the input is bad.
    static func decode(_ logits: UnsafeBufferPointer<Float>, frames: Int, allowed: [Bool], pieces: [String],
                       lm: CTCCharLM, cancelled: () -> Bool = { false }) -> [(id: Int, p: Float)]? {
        let v = pieces.count
        guard frames > 0, v > 1, logits.count == frames * v, allowed.count == v else { return nil }
        let scalars = pieces.map { $0.unicodeScalars.filter { !$0.properties.isWhitespace }.map { lm.code($0) } }
        var scorer = CTCCharLM.Scorer(lm)
        var beams: [[Int]: State] = [[]: State(blank: 0, nonblank: neg, history: [lm.start], peaks: [])]
        var extra: [[Int]: (bonus: Double, history: [UInt8])] = [:]
        for t in 0..<frames {
            if t % 20 == 0, cancelled() { return nil }
            let row = logits.baseAddress! + t * v
            var peak = -Float.infinity
            for i in 0..<v where allowed[i] { peak = max(peak, row[i]) }
            guard peak.isFinite else { return nil }
            var sum: Float = 0
            for i in 0..<v where allowed[i] { sum += expf(row[i] - peak) }
            let norm = Double(peak) + Double(log(sum))
            let blank = Double(row[0]) - norm
            var tokens: [(id: Int, lp: Double)] = []
            for i in 1..<v where allowed[i] {
                let lp = Double(row[i]) - norm
                if lp > prune { tokens.append((i, lp)) }
            }
            if tokens.count > topK { tokens.sort { $0.lp > $1.lp }; tokens.removeLast(tokens.count - topK) }
            var next: [[Int]: State] = [:]
            for prefix in beams.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                let state = beams[prefix]!, total = state.total
                var same = next[prefix] ?? State(history: state.history, peaks: state.peaks)
                same.blank = add(same.blank, total + blank)
                next[prefix] = same
                for (token, lp) in tokens {
                    let probability = Float(exp(lp))
                    let repeated = prefix.last == token
                    if repeated {
                        var unchanged = next[prefix]!
                        unchanged.nonblank = add(unchanged.nonblank, state.nonblank + lp)
                        unchanged.peaks[unchanged.peaks.count - 1] = max(unchanged.peaks.last!, probability)
                        next[prefix] = unchanged
                    }
                    let extended = prefix + [token]
                    if extra[extended] == nil {
                        let written = scalars[token]
                        extra[extended] = (alpha * scorer.score(state.history, written) + beta * Double(written.count),
                                           state.history + written)
                    }
                    let bonus = extra[extended]!
                    var value = next[extended] ?? State(history: bonus.history, peaks: state.peaks + [probability])
                    value.nonblank = add(value.nonblank, (repeated ? state.blank : total) + lp + bonus.bonus)
                    value.peaks[value.peaks.count - 1] = max(value.peaks.last!, probability)
                    next[extended] = value
                }
            }
            let keys = next.keys.sorted {
                let a = next[$0]!.total, b = next[$1]!.total
                return a == b ? $0.lexicographicallyPrecedes($1) : a > b
            }.prefix(width)
            beams = Dictionary(uniqueKeysWithValues: keys.map { ($0, next[$0]!) })
        }
        guard let best = beams.max(by: { x, y in
            let a = x.value.total + alpha * scorer.ending(x.value.history)
            let b = y.value.total + alpha * scorer.ending(y.value.history)
            return a == b ? y.key.lexicographicallyPrecedes(x.key) : a < b
        }) else { return nil }
        return zip(best.key, best.value.peaks).map { (id: $0, p: $1) }
    }
}
