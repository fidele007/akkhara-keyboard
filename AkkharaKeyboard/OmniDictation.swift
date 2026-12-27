import CoreML
import Foundation

/// What KhmerDictation needs from a speech model: whisper.cpp (WhisperContext) or Core ML CTC (OmniContext).
protocol SpeechModel: AnyObject, Sendable {
    nonisolated var usesGPU: Bool { get }
    /// Milliseconds of the last transcribe(): the network, then turning its output into text.
    nonisolated var lastTimings: (encode: Float, decode: Float) { get }
    nonisolated func transcribe(_ samples: [Float], cancellation: WhisperCancellation) -> Transcript
}

extension WhisperContext: SpeechModel {}

/// Darayut/Omnilingual-ASR-Khm (a 300M wav2vec2 CTC model over Khmer letter clusters, akkhara-asr
/// tools/khmer_asr/export_coreml.py) through Core ML on the CPU: with a flexible input length the GPU
/// compiler crashes and the Neural Engine never finishes compiling. A model directory `omni-khm-*` holds
/// `model.mlmodelc` (input "audio": 1 × samples at 16 kHz, 0.5–30 s; output "logits": 1 × frames × vocab)
/// and `vocab.json` ({cluster: id}, id 0 the CTC blank). Clusters with Latin letters are never written:
/// dictation is Khmer, and on everyday speech that lowered errors (7.7% → 7.3% of letters).
final class OmniContext: SpeechModel, @unchecked Sendable {
    nonisolated private let model: MLModel
    nonisolated private let clusters: [String]
    nonisolated private let allowed: [Bool]
    nonisolated private let lock = NSLock()
    nonisolated let usesGPU = false
    nonisolated(unsafe) private(set) var lastTimings: (encode: Float, decode: Float) = (0, 0)
    nonisolated static let maxSamples = 480_000, minSamples = 8_000

    nonisolated init?(directory: URL) {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        guard let model = try? MLModel(contentsOf: directory.appendingPathComponent("model.mlmodelc"), configuration: config),
              let data = try? Data(contentsOf: directory.appendingPathComponent("vocab.json")),
              let vocab = try? JSONDecoder().decode([String: Int].self, from: data) else { return nil }
        var clusters = [String](repeating: "", count: vocab.count)
        for (s, i) in vocab where i < clusters.count { clusters[i] = s }
        self.model = model
        self.clusters = clusters
        allowed = clusters.enumerated().map { i, s in i == 0 || (!s.hasPrefix("<") && s.unicodeScalars.allSatisfy { !($0.isASCII && CharacterSet.letters.contains($0)) }) }
    }

    nonisolated func transcribe(_ samples: [Float], cancellation: WhisperCancellation) -> Transcript {
        transcribe(samples, cancellation: cancellation, reviewEnabled: false)
    }

    nonisolated func transcribe(_ samples: [Float], cancellation: WhisperCancellation, reviewEnabled: Bool) -> Transcript {
        lock.lock(); defer { lock.unlock() }
        var tokens: [(id: Int, p: Float)] = []
        var emissionMs: [Int] = []
        var evidence: [DictationReviewEvidence] = []
        var network = 0.0, text = 0.0
        // ponytail: audio past 30 s is cut into 30 s pieces, which can split a word; the live session commits every 25 s.
        for start in stride(from: 0, to: samples.count, by: Self.maxSamples) {
            guard !cancellation.isCancelled else { return Transcript() }
            var piece = Array(samples[start..<min(start + Self.maxSamples, samples.count)])
            if piece.count < Self.minSamples { piece += [Float](repeating: 0, count: Self.minSamples - piece.count) }
            let began = Date()
            guard let input = try? MLMultiArray(shape: [1, NSNumber(value: piece.count)], dataType: .float32) else { return Transcript() }
            piece.withUnsafeBufferPointer { src in
                input.withUnsafeMutableBytes { dst, _ in dst.copyMemory(from: UnsafeRawBufferPointer(src)) }
            }
            guard let out = try? model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio": input])),
                  let logits = out.featureValue(for: "logits")?.multiArrayValue else { return Transcript() }
            network += Date().timeIntervalSince(began)
            let decodeBegan = Date()
            let shaped = MLShapedArray<Float>(converting: logits)
            if reviewEnabled, samples.count <= Self.maxSamples {
                if let reading = DictationReviewBeam.decode(shaped.scalars, frames: shaped.shape[1], pieces: clusters,
                                                           cancelled: { cancellation.isCancelled }) {
                    evidence.append(reading)
                }
            }
            tokens += beam(shaped, cancellation, emissionMs: &emissionMs) ?? greedy(shaped)
            text += Date().timeIntervalSince(decodeBegan)
        }
        lastTimings = (Float(network * 1000), Float(text * 1000))
        var result = Self.transcript(of: tokens.map { (clusters[$0.id], $0.p) })
        if samples.count <= Self.maxSamples { result.emissionMs = emissionMs }
        result.reviewEvidence = evidence.filter { $0.text == result.text }
        return result
    }

    /// CTC prefix beam search with the character LM (CTCLanguageModel.swift); nil, so greedy, if the LM isn't bundled.
    nonisolated private func beam(_ logits: MLShapedArray<Float>, _ cancellation: WhisperCancellation, emissionMs: inout [Int]) -> [(id: Int, p: Float)]? {
        guard let lm = CTCCharLM.shared else { return nil }
        let frames = logits.shape[1]
        return logits.withUnsafeShapedBufferPointer { buf, _, _ in
            guard let tokens = CTCLMBeam.decode(buf, frames: frames, allowed: allowed, pieces: clusters,
                                                lm: lm, cancelled: { cancellation.isCancelled }) else { return nil }
            emissionMs = DictationTiming.milliseconds(tokens.map(\.id), pieces: clusters, logits: buf,
                                                      frames: frames, cancelled: { cancellation.isCancelled })
            return tokens
        }
    }

    /// CTC best path over the allowed clusters: repeats merged, blanks dropped, each cluster with its
    /// highest probability over the frames that wrote it.
    nonisolated private func greedy(_ logits: MLShapedArray<Float>) -> [(id: Int, p: Float)] {
        let frames = logits.shape[1], v = logits.shape[2]
        var out: [(id: Int, p: Float)] = [], prev = -1
        logits.withUnsafeShapedBufferPointer { buf, _, _ in
            for t in 0..<frames {
                let row = buf.baseAddress! + t * v
                var best = 0, top = -Float.infinity, peak = -Float.infinity
                for i in 0..<v {
                    peak = max(peak, row[i])
                    if allowed[i], row[i] > top { top = row[i]; best = i }
                }
                var sum: Float = 0
                for i in 0..<v { sum += expf(row[i] - peak) }
                let p = expf(top - peak) / sum
                if best != 0, !clusters[best].hasPrefix("<") {
                    if best == prev, let last = out.indices.last { out[last].p = max(out[last].p, p) } else { out.append((best, p)) }
                }
                prev = best
            }
        }
        return out
    }

    /// The clusters' text with spaces collapsed, and the clusters the model gave under
    /// WhisperContext.unsureBelow marked unsure (with no single character to offer instead).
    nonisolated static func transcript(of tokens: [(cluster: String, p: Float)]) -> Transcript {
        var result = Transcript()
        var length = 0
        for (cluster, p) in tokens {
            if cluster == " " {
                if length > 0, !result.text.hasSuffix(" ") { result.text += " "; length += 1 }
                continue
            }
            let n = (cluster as NSString).length
            if p < WhisperContext.unsureBelow { result.unsure.append(DictationLink.Unsure(range: NSRange(location: length, length: n), instead: "")) }
            result.text += cluster
            length += n
        }
        if result.text.hasSuffix(" ") { result.text.removeLast() }
        return result
    }
}
