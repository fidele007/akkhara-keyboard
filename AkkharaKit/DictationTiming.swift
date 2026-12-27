import Foundation

/// Locate the chosen CTC sequence in the original logits. The beam sums paths,
/// so a token's confidence alone cannot tell us when it was spoken.
nonisolated enum DictationTiming {
    /// Energy per 20 ms, in the same frame units as the CTC timestamps.
    static func power(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: 320).map { i in
            samples[i..<min(i + 320, samples.count)].reduce(Float(0)) { $0 + $1 * $1 }
        }
    }

    /// Longest run at least 20 dB below the loudest frame between two emissions.
    /// Missing or silent audio cannot establish whether the speaker paused.
    static func quietMs(from: Int, to: Int, power: [Float]) -> Int? {
        let start = from / 20, end = to / 20
        guard start >= 0, start < end, end <= power.count else { return nil }
        let interval = power[start..<end]
        guard let peak = interval.max(), peak.isFinite, peak > 0 else { return nil }
        var run = 0, longest = 0
        for value in interval {
            run = value <= peak * 0.01 ? run + 20 : 0
            longest = max(run, longest)
        }
        return longest
    }

    /// First emitting frame per token on the highest scoring valid CTC path.
    /// Even states are blanks. Equal consecutive labels require a blank between them.
    static func align(_ ids: [Int], logits: UnsafeBufferPointer<Float>, frames: Int,
                      vocabulary: Int, cancelled: () -> Bool = { false }) -> [Int] {
        guard !ids.isEmpty, ids.count <= frames, frames <= 1600, vocabulary > 1,
              logits.count == frames * vocabulary, ids.allSatisfy({ (1..<vocabulary).contains($0) }) else { return [] }
        let states = ids.count * 2 + 1
        var back = [UInt8](repeating: 0, count: frames * states)
        var scores = [Float](repeating: -.infinity, count: states)
        scores[0] = 0
        for t in 0..<frames {
            if t % 20 == 0 && cancelled() { return [] }
            // Descend so the predecessor scores still belong to the previous frame.
            // The log-softmax normalizer is constant across paths at a given frame.
            for s in stride(from: min(states - 1, 2 * t + 1), through: 0, by: -1) {
                let label = s.isMultiple(of: 2) ? 0 : ids[s / 2]
                var best = s
                if s > 0 && scores[s - 1] > scores[best] { best = s - 1 }
                if s > 1 && label != 0 && ids[s / 2 - 1] != label && scores[s - 2] > scores[best] {
                    best = s - 2
                }
                scores[s] = scores[best] + logits[t * vocabulary + label]
                back[t * states + s] = UInt8(s - best)
            }
        }
        var state = scores[states - 1] > scores[states - 2] ? states - 1 : states - 2
        guard scores[state].isFinite else { return [] }
        var starts = [Int](repeating: 0, count: ids.count)
        for t in (0..<frames).reversed() {
            if !state.isMultiple(of: 2) { starts[state / 2] = t }
            state -= Int(back[t * states + state])
        }
        return starts
    }

    /// One millisecond offset per UTF-16 unit, with the same space collapse as
    /// the two transcript builders. Omnilingual has a 320-sample stride at 16 kHz.
    static func milliseconds(_ ids: [Int], pieces: [String], logits: UnsafeBufferPointer<Float>,
                             frames: Int, cancelled: () -> Bool = { false }) -> [Int] {
        let clusters = ids.map { pieces[$0] }
        guard KhmerTranscriptCleanup.hasCandidate(clusters.filter { $0 != " " }.joined()) else { return [] }
        let starts = align(ids, logits: logits, frames: frames, vocabulary: pieces.count, cancelled: cancelled)
        var times: [Int] = []
        var space = false
        for (cluster, frame) in zip(clusters, starts) {
            if cluster == " " {
                if !times.isEmpty { space = true }
                continue
            }
            if space { times.append(frame * 20); space = false }
            times.append(contentsOf: repeatElement(frame * 20, count: cluster.utf16.count))
        }
        return times
    }
}
