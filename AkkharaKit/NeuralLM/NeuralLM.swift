//
//  NeuralLM.swift
//  AkkharaKit
//
//  English word LSTM (tools/neural_lm) that judges a real word against its
//  sentence: "I came form the office" → from. Built by
//  tools/neural_lm/to_coreml.py (ship=1): EnglishWordLSTM.mlpackage takes one
//  step for a batch of hypotheses (token ids, LSTM state in → log-probs of
//  the next word, new state out), and EnglishWordLSTM_vocab.txt holds its
//  words, line n = token id n. 8-bit weights, 3.9 MB, CPU only.
//
//  The keyboard asks once the word after the one judged is typed: the
//  benchmark (tools/neural_lm/README.md) fixes about as many slips with one
//  word ahead as with two, and next to none with none ahead.
//
//  KhmerWordLSTM (tools/khmer_lm, same shape, 3.4 MB) ranks roman→Khmer
//  candidates and next words by the whole sentence before them, its tokens
//  the dictionary segmenter's words (AkkharaCorrector.khmerModelTokens).
//

#if canImport(CoreML)
import Accelerate
import CoreML
#endif
import Foundation
#if canImport(os)
import os
#endif

/// The model that judges a correctly spelled word against its sentence
/// (form → from): the dictionary's n-gram counts, or the neural model.
enum RealWordModel: String, CaseIterable {
    case ngram
    case neural
}

final class NeuralLM {

    /// Milliseconds since `start` (a `DispatchTime.now().uptimeNanoseconds`).
    nonisolated private static func ms(since start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    /// How much likelier (in log) the replacement and the word after it must
    /// be than what was typed: 300×. On held-out email text, judged once the
    /// next word is typed (tools/neural_lm/bench_ahead.py coreml=1, the
    /// shipped model), that fixes 38.1% of real-word slips, turns 6.7% into
    /// a third word and changes 0.19% of correct words, against 27.6% /
    /// 2.9% / 0.04% at 3000×: more fixes, as long as the context backs them.
    static let threshold = log(300.0)

    /// The English model in the app's bundle, loaded on first use; nil if missing.
    static let bundled = named("EnglishWordLSTM")
    /// The Khmer model, loaded on first use; nil if missing.
    nonisolated static let khmer = named("KhmerWordLSTM")

    nonisolated private static func named(_ name: String) -> NeuralLM? {
        #if canImport(CoreML)
        let bundle = Bundle(for: NeuralLM.self)
        guard let model = bundle.url(forResource: name, withExtension: "mlmodelc"),
              let vocabulary = bundle.url(forResource: "\(name)_vocab", withExtension: "txt")
        else { return nil }
        #else
        // Elsewhere the same weights in 8-bit (tools/neural_lm/to_android.py), run by LSTMStep.
        guard let model = EngineResources.url(forResource: name, withExtension: "aklm"),
              let vocabulary = EngineResources.url(forResource: "\(name)_vocab", withExtension: "txt")
        else { return nil }
        #endif
        let start = DispatchTime.now().uptimeNanoseconds
        defer { TimingLog.record(String(format: "neural model %@ loaded in %.1f ms", name, ms(since: start))) }
        return NeuralLM(model: model, vocabulary: vocabulary)
    }

    nonisolated private static let sentenceStart: Int32 = 1
    nonisolated private static let unknown: Int32 = 2
    /// The model takes at most this many hypotheses in one step.
    nonisolated private static let maxBatch = 64
    /// Words of context kept before the judged word.
    private static let maxContext = 48

    #if canImport(CoreML)
    // All predictions are serialized by lock, including background dictation.
    nonisolated(unsafe) private let model: MLModel
    #else
    private let model: LSTMStep
    #endif
    let words: [String]
    private let ids: [String: Int32]
    private let hidden: Int

    private let lock = NSLock()
    /// The token ids last run through the model, the state after each, and
    /// the log-probs of the word after the last: the sentence grows a word
    /// at a time, so each check steps only the new words.
    private var prefix: [Int32] = []
    private var states: [(h: [Float], c: [Float])] = []
    private var prefixLogProbs: [Float16] = []
    /// The last batch of hypotheses stepped after `prefix` (the typed word
    /// and its neighbours), and the log-probs of the word after each:
    /// reused while the next word is typed. Log-probs stay 16-bit, as the
    /// model outputs them: a check reads one per row of a million.
    private var batchKey: [Int32] = []
    private var batchLogProbs: [Float16] = []

    nonisolated init?(model url: URL, vocabulary: URL) {
        #if canImport(CoreML)
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        guard let model = try? MLModel(contentsOf: url, configuration: configuration),
              let text = try? String(contentsOf: vocabulary, encoding: .utf8),
              let hidden = model.modelDescription.inputDescriptionsByName["h"]?
                .multiArrayConstraint?.shape.last?.intValue
        else { return nil }
        #else
        guard let model = (try? Data(contentsOf: url)).flatMap(LSTMStep.init),
              let text = try? String(contentsOf: vocabulary, encoding: .utf8)
        else { return nil }
        let hidden = model.hidden
        #endif
        let words = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var ids: [String: Int32] = [:]
        for (index, word) in words.enumerated() where !word.isEmpty {
            ids[word] = Int32(index)
        }
        self.model = model
        self.words = words
        self.ids = ids
        self.hidden = hidden
    }

    /// Whether the model knows the lowercase word `word`.
    nonisolated func knows(_ word: String) -> Bool {
        guard let id = ids[word] else { return false }
        return id > Self.unknown
    }

    /// The neighbour of the real word `word` (a `candidates` entry: words one
    /// slip away) the sentence calls for instead — the one that, after the
    /// words `left` (this sentence's, lowercase tokens), makes itself and
    /// `next`, the word typed after it, `threshold` likelier than `word`
    /// does. Nil to keep `word`.
    func replacement(for word: String, candidates: [String], left: [String], next: String,
                     threshold: Double = NeuralLM.threshold) -> String? {
        guard let typed = ids[word], typed > Self.unknown else { return nil }
        let candidates = Array(candidates.filter(knows).prefix(Self.maxBatch - 1))
        guard !candidates.isEmpty else { return nil }
        let hypotheses = [typed] + candidates.map { ids[$0]! }
        let following = ids[next] ?? Self.unknown
        let context = [Self.sentenceStart] + left.suffix(Self.maxContext).map { ids[$0] ?? Self.unknown }

        let signpost = typingSignposter.beginInterval("Neural replacement")
        defer { typingSignposter.endInterval("Neural replacement", signpost) }
        let start = DispatchTime.now().uptimeNanoseconds
        lock.lock(); defer { lock.unlock() }
        let waited = Self.ms(since: start)
        defer {
            TimingLog.record(String(format: "neural replacement: %d hypotheses, lock wait %.1f ms, total %.1f ms",
                                    hypotheses.count, waited, Self.ms(since: start)))
        }
        guard let totals = try? self.scores(of: hypotheses, after: context, followedBy: following),
              let best = totals.indices.dropFirst().max(by: { totals[$0] < totals[$1] }),
              Double(totals[best] - totals[0]) > threshold else { return nil }
        return candidates[best - 1]
    }

    /// P(word | left) for each of `words` the model knows, after the words
    /// `left` (this sentence's, lowercase tokens): how well each candidate
    /// for a misspelled word fits the sentence. Nil if the model fails.
    func probabilities(of words: [String], after left: [String]) -> [String: Double]? {
        let context = [Self.sentenceStart] + left.suffix(Self.maxContext).map { ids[$0] ?? Self.unknown }
        let signpost = typingSignposter.beginInterval("Neural probabilities")
        defer { typingSignposter.endInterval("Neural probabilities", signpost) }
        let start = DispatchTime.now().uptimeNanoseconds
        lock.lock(); defer { lock.unlock() }
        let waited = Self.ms(since: start)
        defer { TimingLog.record(String(format: "neural probabilities: lock wait %.1f ms, total %.1f ms", waited, Self.ms(since: start))) }
        guard (try? advance(to: context)) != nil else { return nil }
        var out: [String: Double] = [:]
        for word in words {
            if let id = ids[word], id > Self.unknown { out[word] = exp(Double(Float(prefixLogProbs[Int(id)]))) }
        }
        return out
    }

    /// The model's guess for one place in a sentence: log P(word | the words before).
    struct Guess {
        fileprivate let model: NeuralLM
        fileprivate let logProbs: [Float16]

        /// log P(`word`), a word the model doesn't know as "<unk>".
        func callAsFunction(_ word: String) -> Double {
            Double(Float(logProbs[Int(model.ids[word] ?? NeuralLM.unknown)]))
        }

        /// The best log-prob of any word here.
        var best: Double { Double(Float(logProbs.max() ?? 0)) }

        /// The `limit` likeliest words, best first; never "<num>" and the like.
        func top(_ limit: Int) -> [String] {
            var best: [(id: Int, logProb: Float16)] = []
            for (id, logProb) in logProbs.enumerated() where best.count < limit || logProb > best[best.count - 1].logProb {
                guard id < model.words.count, !model.words[id].hasPrefix("<"), !model.words[id].isEmpty else { continue }
                best.insert((id, logProb), at: best.firstIndex { $0.logProb < logProb } ?? best.count)
                if best.count > limit { best.removeLast() }
            }
            return best.map { model.words[$0.id] }
        }
    }

    /// The model's guess at each place of `words` after the words `left`: before each word
    /// (k: given left and words[..<k]) and after the last, words.count + 1 in all. One step
    /// a word. Nil if the model fails.
    func guesses(along words: [String], after left: [String]) -> [Guess]? {
        let context = [Self.sentenceStart] + left.suffix(Self.maxContext).map { ids[$0] ?? Self.unknown }
        let tokens = words.map { ids[$0] ?? Self.unknown }
        lock.lock(); defer { lock.unlock() }
        var out: [Guess] = []
        for k in 0...tokens.count {
            guard (try? advance(to: Array((context + tokens[..<k]).suffix(Self.maxContext + 1)))) != nil else { return nil }
            out.append(Guess(model: self, logProbs: prefixLogProbs))
        }
        return out
    }

    /// log P(word | left) + log P(its `next` | left, word) for each of
    /// `words` (`next` nil: the sentence ends), in one batched step: how
    /// well each reading of a dictated word fits its sentence. Nil if the
    /// model fails.
    func logProbs(of words: [String], followedBy next: [String?], after left: [String]) -> [Double]? {
        let context = [Self.sentenceStart] + left.suffix(Self.maxContext).map { ids[$0] ?? Self.unknown }
        lock.lock(); defer { lock.unlock() }
        var out: [Double] = []
        for chunk in stride(from: 0, to: words.count, by: Self.maxBatch) {
            let range = chunk..<min(chunk + Self.maxBatch, words.count)
            let hypotheses = words[range].map { ids[$0] ?? Self.unknown }
            guard (try? scores(of: hypotheses, after: context, followedBy: Self.unknown)) != nil else { return nil }
            let v = batchLogProbs.count / hypotheses.count
            for (i, (id, following)) in zip(hypotheses, next[range]).enumerated() {
                let after = following.map { Double(Float(batchLogProbs[i * v + Int(ids[$0] ?? Self.unknown)])) } ?? 0
                out.append(Double(Float(prefixLogProbs[Int(id)])) + after)
            }
        }
        return out
    }

    /// Full-sentence likelihoods for opt-in dictation review, matching the offline
    /// experiment. Every sentence starts at <s>; no EOS or invented right context.
    nonisolated func sentenceScores(_ readings: [[[String]]]) -> [Double]? {
        guard readings.count <= 32 else { return nil }
        var sequences: [[Int32]] = [], owners: [Int] = []
        for (i, sentences) in readings.enumerated() {
            for words in sentences where !words.isEmpty {
                guard words.count <= 256 else { return nil }
                // The vocabulary also contains a learned literal <unk> entry.
                // Unknown dictionary spans in the offline experiment use the
                // reserved OOV ID 2, not that duplicate vocabulary entry.
                sequences.append(words.map { $0 == "<unk>" ? Self.unknown : ids[$0] ?? Self.unknown }); owners.append(i)
            }
        }
        lock.lock(); defer { lock.unlock() }
        var totals = [Double](repeating: 0, count: readings.count)
        for start in stride(from: 0, to: sequences.count, by: Self.maxBatch) {
            let batch = Array(sequences[start..<min(start + Self.maxBatch, sequences.count)])
            var h = [Float](repeating: 0, count: batch.count * hidden), c = h
            for pos in 0..<(batch.map(\.count).max() ?? 0) {
                let input = batch.map { words in pos == 0 ? Self.sentenceStart : pos <= words.count ? words[pos - 1] : 0 }
                guard let out = try? step(input, h: h, c: c, logProbs: true) else { return nil }
                h = out.h; c = out.c
                let v = out.logProbs.count / batch.count
                for (j, words) in batch.enumerated() where pos < words.count {
                    totals[owners[start + j]] += Double(Float(out.logProbs[j * v + Int(words[pos])]))
                }
            }
        }
        return totals
    }

    /// The `limit` words likeliest after the words `left` (this sentence's
    /// tokens), best first; never "<num>" and the like. Nil if the model fails.
    func nextWords(after left: [String], limit: Int) -> [String]? {
        let context = [Self.sentenceStart] + left.suffix(Self.maxContext).map { ids[$0] ?? Self.unknown }
        let signpost = typingSignposter.beginInterval("Neural next words")
        defer { typingSignposter.endInterval("Neural next words", signpost) }
        lock.lock(); defer { lock.unlock() }
        guard (try? advance(to: context)) != nil else { return nil }
        var best: [(id: Int, logProb: Float16)] = []
        for (id, logProb) in prefixLogProbs.enumerated()
        where best.count < limit || logProb > best[best.count - 1].logProb {
            guard id < words.count, !words[id].hasPrefix("<"), !words[id].isEmpty else { continue }
            best.insert((id, logProb), at: best.firstIndex { $0.logProb < logProb } ?? best.count)
            if best.count > limit { best.removeLast() }
        }
        return best.map { words[$0.id] }
    }

    /// log P(hypothesis | context) + log P(following | context, hypothesis)
    /// for each hypothesis. Lock held.
    private func scores(of hypotheses: [Int32], after context: [Int32], followedBy following: Int32) throws -> [Float] {
        try advance(to: context)
        let key = context + [-1] + hypotheses
        if key != batchKey {
            let (h, c) = states[states.count - 1]
            let batch = hypotheses.count
            var hs = [Float](), cs = [Float]()
            hs.reserveCapacity(batch * hidden); cs.reserveCapacity(batch * hidden)
            for _ in 0..<batch { hs += h; cs += c }
            batchLogProbs = []
            batchLogProbs = try step(hypotheses, h: hs, c: cs, logProbs: true).logProbs
            batchKey = key
        }
        let v = batchLogProbs.count / hypotheses.count
        return hypotheses.enumerated().map { i, id in
            Float(prefixLogProbs[Int(id)]) + Float(batchLogProbs[i * v + Int(following)])
        }
    }

    /// Runs the model over `context`, reusing the steps it shares with the
    /// last context. Lock held.
    private func advance(to context: [Int32]) throws {
        var shared = zip(prefix, context).prefix { $0.0 == $0.1 }.count
        if shared == context.count, shared == prefix.count, !prefixLogProbs.isEmpty { return }
        // The log-probs are only kept after the whole prefix: a shorter
        // context re-steps its last word.
        if shared == context.count { shared -= 1 }
        prefix.removeSubrange(shared...)
        states.removeSubrange(shared...)
        prefixLogProbs = []
        var h = [Float](repeating: 0, count: hidden)
        var c = h
        if shared > 0 { (h, c) = states[shared - 1] }
        for (index, id) in zip(shared..., context[shared...]) {
            // Only the last step's log-probs are kept, so only they're copied.
            let out = try step([id], h: h, c: c, logProbs: index == context.count - 1)
            (h, c) = (out.h, out.c)
            prefix.append(id)
            states.append((h, c))
            prefixLogProbs = out.logProbs
        }
    }

    #if !canImport(CoreML)
    nonisolated private func step(_ tokens: [Int32], h: [Float], c: [Float], logProbs wantsLogProbs: Bool) throws
        -> (logProbs: [Float16], h: [Float], c: [Float]) {
        model.step(tokens, h: h, c: c, logProbs: wantsLogProbs)
    }
    #else
    /// One model step for a batch of tokens and their states (batch × hidden,
    /// row by row): the log-probs of the next word (batch × vocabulary) and
    /// the new states. The log-probs are left empty unless `logProbs`.
    nonisolated private func step(_ tokens: [Int32], h: [Float], c: [Float], logProbs wantsLogProbs: Bool) throws
        -> (logProbs: [Float16], h: [Float], c: [Float]) {
        let batch = tokens.count
        let start = DispatchTime.now().uptimeNanoseconds
        let token = try MLMultiArray(shape: [NSNumber(value: batch), 1], dataType: .int32)
        let tokenPointer = token.dataPointer.bindMemory(to: Int32.self, capacity: batch)
        for (i, id) in tokens.enumerated() { tokenPointer[i] = id }
        let input = try MLDictionaryFeatureProvider(dictionary: [
            "token": token,
            "h": try Self.array(h, shape: [1, batch, hidden]),
            "c": try Self.array(c, shape: [1, batch, hidden]),
        ])
        // Each prediction's output buffers are autoreleased: drained per step,
        // or a sentence's worth of steps exhausts Core ML's buffer pool. So
        // they're copied out here, never kept.
        let prepared = Self.ms(since: start)
        return try autoreleasepool {
            let output = try model.prediction(from: input)
            let predicted = Self.ms(since: start) - prepared
            defer {
                TimingLog.record(String(format: "  step batch %d: inputs %.1f ms, predict %.1f ms, copy out %.1f ms",
                                        batch, prepared, predicted, Self.ms(since: start) - prepared - predicted))
            }
            guard let logProbs = output.featureValue(for: "logprobs")?.multiArrayValue,
                  let hOut = output.featureValue(for: "h_out")?.multiArrayValue,
                  let cOut = output.featureValue(for: "c_out")?.multiArrayValue
            else { throw CocoaError(.coderValueNotFound) }
            return (wantsLogProbs ? Self.halves(logProbs) : [], Self.floats(hOut), Self.floats(cOut))
        }
    }

    nonisolated private static func array(_ values: [Float], shape: [Int]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: .float32)
        let pointer = array.dataPointer.bindMemory(to: Float.self, capacity: values.count)
        values.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: values.count) }
        return array
    }

    /// The elements of `array` in row-major order as 16-bit floats: the
    /// model's own 16-bit output copied as is, anything else converted.
    nonisolated private static func halves(_ array: MLMultiArray) -> [Float16] {
        let count = array.count
        var rowMajor = [Int](repeating: 1, count: array.shape.count)
        for d in stride(from: rowMajor.count - 2, through: 0, by: -1) { rowMajor[d] = rowMajor[d + 1] * array.shape[d + 1].intValue }
        guard array.dataType == .float16, array.strides.map(\.intValue) == rowMajor else {
            return floats(array).map(Float16.init)
        }
        return [Float16](unsafeUninitializedCapacity: count) { buffer, initialized in
            buffer.baseAddress!.update(from: array.dataPointer.bindMemory(to: Float16.self, capacity: count), count: count)
            initialized = count
        }
    }

    /// The elements of `array` in row-major order, whatever its strides.
    nonisolated private static func floats(_ array: MLMultiArray) -> [Float] {
        let shape = array.shape.map(\.intValue), strides = array.strides.map(\.intValue)
        let count = shape.reduce(1, *)
        var out = [Float](repeating: 0, count: count)
        var rowMajor = [Int](repeating: 1, count: shape.count)
        for d in stride(from: shape.count - 2, through: 0, by: -1) { rowMajor[d] = rowMajor[d + 1] * shape[d + 1] }
        // The model's outputs are 16-bit: converted in one pass, not boxed
        // element by element (a batch's log-probs are a million of them).
        if array.dataType == .float16, strides == rowMajor {
            out.withUnsafeMutableBufferPointer { destination in
                var source = vImage_Buffer(data: array.dataPointer, height: 1, width: vImagePixelCount(count),
                                           rowBytes: count * 2)
                var target = vImage_Buffer(data: destination.baseAddress!, height: 1,
                                           width: vImagePixelCount(count), rowBytes: count * 4)
                _ = vImageConvert_Planar16FtoPlanarF(&source, &target, vImage_Flags(kvImageNoFlags))
            }
            return out
        }
        guard array.dataType == .float32 else {
            for i in 0..<count { out[i] = array[i].floatValue }
            return out
        }
        let source = array.dataPointer.bindMemory(to: Float.self, capacity: 1)
        if strides == rowMajor {
            out.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: source, count: count) }
            return out
        }
        var index = [Int](repeating: 0, count: shape.count)
        for i in 0..<count {
            var offset = 0
            for d in 0..<shape.count { offset += index[d] * strides[d] }
            out[i] = source[offset]
            var d = shape.count - 1
            while d >= 0 {
                index[d] += 1
                if index[d] < shape[d] { break }
                index[d] = 0
                d -= 1
            }
        }
        return out
    }
    #endif

    // MARK: - Words

    /// The sentence `text` as the model's tokens: lowercase words with their
    /// inner apostrophes and hyphens (don't, long-term), "<num>" for a number,
    /// punctuation dropped (tools/latin_ngrams/text_tokens.py).
    static func tokens(in text: String) -> [String] {
        let folded = text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
        let range = NSRange(folded.startIndex..., in: folded)
        return tokenPattern.matches(in: folded, range: range).compactMap { match in
            guard let r = Range(match.range, in: folded) else { return nil }
            let token = folded[r]
            return token.first?.isNumber == true ? "<num>" : token.lowercased()
        }
    }

    private static let tokenPattern = try! NSRegularExpression(
        pattern: "[0-9][0-9.,]*[\\p{L}\\p{M}\\p{N}]*|[\\p{L}\\p{M}]+(?:['-][\\p{L}\\p{M}]+)*")

    private static let letters = Set("abcdefghijklmnopqrstuvwxyz")

    /// Lowercase words one slip from `word`: a neighbouring key, a dropped
    /// letter, an extra letter (the same or a neighbouring key), or two
    /// letters swapped. Mirrors `edits1` in tools/neural_lm/bench.py.
    static func oneSlips(of word: String) -> Set<String> {
        let w = Array(word)
        var out = Set<String>()
        for i in w.indices {
            let neighbours = Levenshtein.neighbours(of: w[i]).filter { letters.contains($0) }
            for n in neighbours {
                var s = w; s[i] = n; out.insert(String(s))
            }
            if w.count > 1 {
                var s = w; s.remove(at: i); out.insert(String(s))
            }
            for n in neighbours + [w[i]] where letters.contains(n) {
                var after = w; after.insert(n, at: i + 1); out.insert(String(after))
                var before = w; before.insert(n, at: i); out.insert(String(before))
            }
            if i + 1 < w.count, w[i] != w[i + 1] {
                var s = w; s.swapAt(i, i + 1); out.insert(String(s))
            }
        }
        out.remove(word)
        return out
    }
}
