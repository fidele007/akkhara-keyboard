//
//  LSTMStep.swift
//  AkkharaCore (Android)
//
//  NeuralLM's model step without Core ML: the word LSTM (tools/neural_lm/lm.py)
//  run in plain Swift from the 8-bit weights tools/neural_lm/to_android.py
//  writes (.aklm). One layer: embedding 128, LSTM 512, a 512 → 128
//  projection, and the output tied to the embedding.
//

import Foundation

final class LSTMStep {
    let vocabulary: Int
    let embedding: Int
    let hidden: Int

    // Dequantized once, never freed: the two models live as long as the engine.
    private let emb: UnsafeMutablePointer<Float>
    private let inputWeights: UnsafeMutablePointer<Float>
    private let hiddenWeights: UnsafeMutablePointer<Float>
    private let gateBias: UnsafeMutablePointer<Float>
    private let projection: UnsafeMutablePointer<Float>
    private let projectionBias: UnsafeMutablePointer<Float>
    private let outputBias: UnsafeMutablePointer<Float>

    init?(data: Data) {
        guard data.count > 16, data.prefix(4) == Data("AKLM".utf8) else { return nil }
        var offset = 4
        func int() -> Int {
            defer { offset += 4 }
            return Int(Int32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int32.self) }))
        }
        let (v, e, h) = (int(), int(), int())
        // Rows of int8 with a float32 scale each, then float32 vectors.
        let matrices = (4 * v + v * e) + (16 * h + 4 * h * e) + (16 * h + 4 * h * h) + (4 * e + e * h)
        guard data.count == 16 + matrices + 4 * (4 * h + e + v) else { return nil }
        func matrix(_ rows: Int, _ columns: Int) -> UnsafeMutablePointer<Float> {
            let out = UnsafeMutablePointer<Float>.allocate(capacity: rows * columns)
            data.withUnsafeBytes { bytes in
                let scales = bytes.baseAddress! + offset
                let values = (bytes.baseAddress! + offset + 4 * rows).assumingMemoryBound(to: Int8.self)
                for r in 0..<rows {
                    let scale = scales.loadUnaligned(fromByteOffset: 4 * r, as: Float.self)
                    for c in 0..<columns { out[r * columns + c] = Float(values[r * columns + c]) * scale }
                }
            }
            offset += 4 * rows + rows * columns
            return out
        }
        func vector(_ count: Int) -> UnsafeMutablePointer<Float> {
            let out = UnsafeMutablePointer<Float>.allocate(capacity: count)
            data.withUnsafeBytes { bytes in
                for i in 0..<count { out[i] = bytes.loadUnaligned(fromByteOffset: offset + 4 * i, as: Float.self) }
            }
            offset += 4 * count
            return out
        }
        vocabulary = v; embedding = e; hidden = h
        emb = matrix(v, e)
        inputWeights = matrix(4 * h, e)
        hiddenWeights = matrix(4 * h, h)
        gateBias = vector(4 * h)
        projection = matrix(e, h)
        projectionBias = vector(e)
        outputBias = vector(v)
    }

    /// NeuralLM's step: for a batch of tokens and their states (batch ×
    /// hidden, row by row), the new states and, when asked, the log-probs of
    /// the next word (batch × vocabulary). PyTorch's gates: input, forget, cell, output.
    func step(_ tokens: [Int32], h: [Float], c: [Float], logProbs wantsLogProbs: Bool)
        -> (logProbs: [Float16], h: [Float], c: [Float]) {
        let batch = tokens.count, H = hidden, E = embedding, V = vocabulary
        var hOut = [Float](repeating: 0, count: batch * H)
        var cOut = [Float](repeating: 0, count: batch * H)
        var gates = [Float](repeating: 0, count: 4 * H)
        h.withUnsafeBufferPointer { h in
            for b in 0..<batch {
                let x = emb + Int(tokens[b]) * E
                let state = h.baseAddress! + b * H
                for r in 0..<(4 * H) {
                    gates[r] = gateBias[r] + Self.dot(inputWeights + r * E, x, E) + Self.dot(hiddenWeights + r * H, state, H)
                }
                for j in 0..<H {
                    let input = Self.sigmoid(gates[j]), forget = Self.sigmoid(gates[H + j])
                    let cell = tanh(gates[2 * H + j]), output = Self.sigmoid(gates[3 * H + j])
                    let next = forget * c[b * H + j] + input * cell
                    cOut[b * H + j] = next
                    hOut[b * H + j] = output * tanh(next)
                }
            }
        }
        guard wantsLogProbs else { return ([], hOut, cOut) }

        // Projected to the embedding's size, then scored against every word's embedding.
        var projected = [Float](repeating: 0, count: batch * E)
        hOut.withUnsafeBufferPointer { hOut in
            for b in 0..<batch {
                for r in 0..<E {
                    projected[b * E + r] = projectionBias[r] + Self.dot(projection + r * H, hOut.baseAddress! + b * H, H)
                }
            }
        }
        var logits = [Float](repeating: 0, count: batch * V)
        projected.withUnsafeBufferPointer { projected in
            for word in 0..<V {
                let row = emb + word * E
                for b in 0..<batch {
                    logits[b * V + word] = outputBias[word] + Self.dot(row, projected.baseAddress! + b * E, E)
                }
            }
        }
        var out = [Float16](repeating: 0, count: batch * V)
        for b in 0..<batch {
            let row = logits[(b * V)..<((b + 1) * V)]
            let top = row.max() ?? 0
            let total = log(row.reduce(Float(0)) { $0 + exp($1 - top) }) + top
            for word in 0..<V { out[b * V + word] = Float16(logits[b * V + word] - total) }
        }
        return (out, hOut, cOut)
    }

    @inline(__always) private static func sigmoid(_ x: Float) -> Float { 1 / (1 + exp(-x)) }

    /// a · b over `count` floats (a multiple of 8).
    @inline(__always) private static func dot(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ count: Int) -> Float {
        var sum = SIMD8<Float>(repeating: 0)
        var i = 0
        while i < count {
            sum += UnsafeRawPointer(a + i).loadUnaligned(as: SIMD8<Float>.self)
                * UnsafeRawPointer(b + i).loadUnaligned(as: SIMD8<Float>.self)
            i += 8
        }
        return sum.sum()
    }
}
