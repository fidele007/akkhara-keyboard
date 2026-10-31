//
//  WordSegNet.swift
//  AkkharaCore (Android)
//
//  AkkharaKeyboardExtension/MLWordSegmenter.swift without Core ML: the same network (Embedding 114×256 →
//  BiLSTM 64 → BiLSTM 32 → Dense 64 relu → Dense 1; sigmoid ≥ 0.55 starts a word) run in plain Swift from
//  the float32 weights tools/export_wordseg_for_android.py writes (WordSegModel.akws), matching Core ML to
//  about 1e-6. It runs on the model's full 328 positions, padding included, because the backward LSTMs
//  read the padding first and the answer depends on it.
//

import Foundation

final class MLWordSegmenter {
    static let maxScalars = 328
    private static let threshold = 0.55
    private static let vocabularySize = 114

    /// Character table as in MLWordSegmenter.swift (index 0 = pad, 1 = unknown); entries past the
    /// embedding's 114 rows map to unknown.
    private static let scalarIndex: [Unicode.Scalar: Int] = {
        let table = "P" + "U"
            + "កខគឃងចឆជឈញដឋឌឍណតថទធនបផពភមយរលវឝឞសហឡអឣឤឥឦឧឨឩឪឫឬឭឮឯឰឱឲឳ"
            + "឴឵ាិីឹឺុូួើឿៀេែៃោៅំះៈ"
            + "្"
            + "៉៊់៌៍៎៏័"
            + "៕។៛ៗ៚៙៘,.? "
            + "០១២៣៤៥៦៧៨៩0123456789"
        var map: [Unicode.Scalar: Int] = [:]
        for (index, scalar) in table.unicodeScalars.enumerated() where index < vocabularySize {
            map[scalar] = index
        }
        return map
    }()

    /// One direction of an LSTM: input weights (inputs × 4·hidden), recurrent weights (hidden × 4·hidden),
    /// bias. Gates in Keras' order: input, forget, cell, output.
    private struct LSTM {
        let inputs: Int, hidden: Int
        let w: [Float], u: [Float], b: [Float]
    }

    private let embedding: [Float]
    private let layers: [(forward: LSTM, backward: LSTM)]
    private let d1w: [Float], d1b: [Float], d2w: [Float], d2b: Float

    private var cache: (input: String, output: [String])?
    private let lock = NSLock()

    init?() {
        guard let url = EngineResources.url(forResource: "WordSegModel", withExtension: "akws"),
              let data = try? Data(contentsOf: url), data.prefix(4) == Data("AKWS".utf8) else { return nil }
        var offset = 4
        func next(_ count: Int) -> [Float]? {
            guard offset + 4 * count <= data.count else { return nil }
            defer { offset += 4 * count }
            return data.withUnsafeBytes { bytes in (0..<count).map { bytes.loadUnaligned(fromByteOffset: offset + 4 * $0, as: Float.self) } }
        }
        func lstm(_ inputs: Int, _ hidden: Int) -> LSTM? {
            guard let w = next(inputs * 4 * hidden), let u = next(hidden * 4 * hidden), let b = next(4 * hidden) else { return nil }
            return LSTM(inputs: inputs, hidden: hidden, w: w, u: u, b: b)
        }
        guard let emb = next(Self.vocabularySize * 256),
              let fw1 = lstm(256, 64), let bw1 = lstm(256, 64), let fw2 = lstm(128, 32), let bw2 = lstm(128, 32),
              let d1w = next(64 * 64), let d1b = next(64), let d2w = next(64), let d2b = next(1),
              offset == data.count else { return nil }
        embedding = emb
        layers = [(fw1, bw1), (fw2, bw2)]
        self.d1w = d1w; self.d1b = d1b; self.d2w = d2w; self.d2b = d2b[0]
    }

    /// The LSTM over `steps` positions of `x` (steps × inputs), one output row of `hidden` per position.
    private func run(_ lstm: LSTM, _ x: [Float], steps: Int, reversed: Bool) -> [Float] {
        let H = lstm.hidden, G = 4 * H, I = lstm.inputs
        var h = [Float](repeating: 0, count: H), c = h
        var out = [Float](repeating: 0, count: steps * H)
        var z = [Float](repeating: 0, count: G)
        for step in 0..<steps {
            let t = reversed ? steps - 1 - step : step
            z = lstm.b
            x.withUnsafeBufferPointer { x in
                lstm.w.withUnsafeBufferPointer { w in
                    for i in 0..<I {
                        let v = x[t * I + i]
                        if v == 0 { continue }
                        let row = i * G
                        for j in 0..<G { z[j] += v * w[row + j] }
                    }
                }
            }
            lstm.u.withUnsafeBufferPointer { u in
                for k in 0..<H {
                    let v = h[k], row = k * G
                    for j in 0..<G { z[j] += v * u[row + j] }
                }
            }
            for j in 0..<H {
                let input = 1 / (1 + exp(-z[j])), forget = 1 / (1 + exp(-z[H + j]))
                let cell = tanh(z[2 * H + j]), output = 1 / (1 + exp(-z[3 * H + j]))
                c[j] = forget * c[j] + input * cell
                h[j] = output * tanh(c[j])
            }
            for j in 0..<H { out[t * H + j] = h[j] }
        }
        return out
    }

    /// The model's logit for each of the 328 positions.
    private func logits(_ indices: [Int]) -> [Float] {
        let n = Self.maxScalars
        var x = [Float](repeating: 0, count: n * 256)
        for (t, index) in indices.enumerated() { for j in 0..<256 { x[t * 256 + j] = embedding[index * 256 + j] } }
        for layer in layers {
            let forward = run(layer.forward, x, steps: n, reversed: false)
            let backward = run(layer.backward, x, steps: n, reversed: true)
            let H = layer.forward.hidden
            x = [Float](repeating: 0, count: n * 2 * H)
            for t in 0..<n {
                for j in 0..<H { x[t * 2 * H + j] = forward[t * H + j]; x[t * 2 * H + H + j] = backward[t * H + j] }
            }
        }
        return (0..<n).map { t in
            var sum = d2b
            for j in 0..<64 {
                var v = d1b[j]
                for k in 0..<64 { v += x[t * 64 + k] * d1w[k * 64 + j] }
                sum += max(v, 0) * d2w[j]
            }
            return sum
        }
    }

    /// Word segments of a spaceless Khmer run, or nil when it is too long to segment.
    func segment(_ run: String) -> [String]? {
        let scalars = Array(run.unicodeScalars)
        guard !scalars.isEmpty, scalars.count <= Self.maxScalars else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let cache, cache.input == run { return cache.output }
        var indices = [Int](repeating: 0, count: Self.maxScalars)
        for (i, scalar) in scalars.enumerated() { indices[i] = Self.scalarIndex[scalar] ?? 1 }
        let scores = logits(indices)
        var words: [String] = []
        var current = ""
        for (i, scalar) in scalars.enumerated() {
            let probability = 1.0 / (1.0 + exp(-Double(scores[i])))
            if probability >= Self.threshold && !current.isEmpty {
                words.append(current)
                current = String(scalar)
            } else {
                current.unicodeScalars.append(scalar)
            }
        }
        if !current.isEmpty { words.append(current) }
        cache = (run, words)
        return words
    }
}
