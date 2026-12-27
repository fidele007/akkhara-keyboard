import Foundation

/// One decoded phrase. Ranges are in the original UTF-16 text on both platforms.
nonisolated enum KhmerTranscriptCleanup {
    // The host does not ship the keyboard's SQLite database. The LSTM vocabulary
    // is frequency-ordered. Give rarer dictionary-only spellings coverage too.
    private static let segmenter: KhmerSegmenter? = {
        guard let model = NeuralLM.khmer,
              let url = EngineResources.url(forResource: "KhmerWords", withExtension: "txt"),
              let list = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var counts = [String: Int]()
        for word in list.split(separator: "\n") { counts[String(word)] = 1 }
        for (rank, word) in model.words.enumerated() where !word.isEmpty {
            counts[word] = max(1, 100_000 / (rank + 1))
        }
        // Low frequency lets អឺ + មនុស្ស win over splitting off the first ម.
        for word in ["អឺម", "អូ", "អូយ"] { counts[word] = 1 }
        return KhmerSegmenter(counts: counts, maxWordScalars: 24, ml: nil)
    }()

    /// Subjects people restart on. They also repeat on purpose, as the object
    /// of one clause and the subject of the next (ជួយគាត់ គាត់…).
    private static let pronouns = ["ខ្ញុំ", "វា", "គេ", "គាត់", "យើង"]
    /// After these a clause begins, so the first copy can only be its subject.
    /// Not បើ: បើខ្ញុំ ខ្ញុំ… ("as for me, I…") is deliberate.
    /// Single lexicon words: ពេលដែល, ពីព្រោះ and ព្រោះថា end in one of these.
    private static let openers: Set = [
        "ក៏", "ថា", "ព្រោះ", "ហើយ", "តែ", "ប៉ុន្តែ", "ពេល", "ដែល",
        "អូ", "អូយ", "បាទ", "ចាស", "អញ្ចឹង", "អ៊ីចឹង", "អឺ", "អឺម", "អ៊ឹម",
    ]
    private static let candidates = ["អឺ", "អ៊ឹម", "ហាហា"]
        + pronouns.flatMap { word in ["", " ", "\u{200B}"].map { word + $0 + word } }

    private struct Word {
        let text: String
        let start: Int
        let known: Bool
        var end: Int { start + text.utf16.count }
    }

    static func hasCandidate(_ text: String) -> Bool {
        candidates.contains(where: { text.contains($0) })
    }

    static func cuts(in text: String, validate: Bool = true, emissionMs: [Int] = [], power: [Float] = []) -> [Range<Int>] {
        guard hasCandidate(text),
              let segmenter, let model = NeuralLM.khmer else { return [] }
        let timed = emissionMs.count == text.utf16.count && (emissionMs.first ?? -1) >= 0
            && (emissionMs.last ?? 0) <= 30_000 && zip(emissionMs, emissionMs.dropFirst()).allSatisfy { $0 <= $1 }
        var cuts: [Range<Int>] = []
        var words: [Word] = []
        var run = "", offset = 0
        // False after Latin text or digits: "respect គេ គេ…" has an object there.
        var clauseStart = true
        func flush() {
            guard !run.isEmpty else { return }
            var start = offset - run.utf16.count
            for piece in segmenter.dictionarySegments(of: run, whole: true) {
                words.append(Word(text: piece.text, start: start, known: !piece.isUnknown))
                start += piece.text.utf16.count
            }
            run = ""
        }
        func finish() {
            defer { words.removeAll(keepingCapacity: true) }
            var i = 0
            while i < words.count {
                let first = words[i]
                var j = i + 1
                defer { i = j }
                guard first.known else { continue }
                let previous = i > 0 ? words[i - 1].text : ""
                let repeated = pronouns.contains(first.text)
                switch first.text {
                case _ where repeated:
                    guard j < words.count, words[j].text == first.text else { continue }
                    // Keep the last copy of the run.
                    while j + 1 < words.count, words[j + 1].text == first.text { j += 1 }
                    guard i == 0 ? clauseStart : openers.contains(previous) else { continue }
                case "អឺ", "អឺម", "អ៊ឹម":
                    guard !["លោក", "លោកស្រី", "ឈ្មោះ", "អ្នក", "បង", "ពាក្យ"].contains(previous) else { continue }
                case "ហាហា":
                    while j < words.count && ["ហា", "ហាហា"].contains(words[j].text) { j += 1 }
                default: continue
                }
                // Don't cut into an unknown word or a partial word in a live preview.
                guard i == 0 || words[i - 1].known, j == words.count || words[j].known else { continue }
                if validate {
                    if j == words.count {
                        guard first.text == "ហាហា" || (i == 0 && first.text == "អឺ") else { continue }
                    } else {
                        // Compare the same following words in both contexts. Summing
                        // sentence scores directly would favour every deletion.
                        guard model.knows(words[j].text) else { continue }
                        let left = words[..<i].suffix(5).map(\.text)
                        let original = left + words[i..<j].map(\.text)
                        let right = words[j...].prefix(2).map(\.text)
                        guard let scores = model.sentenceScores([[left + right], [left], [original + right], [original]]) else { continue }
                        let gain = (scores[0] - scores[1]) - (scores[2] - scores[3])
                        var threshold = repeated ? -1.0 : 0.5
                        if timed, let quiet = DictationTiming.quietMs(from: emissionMs[first.start],
                                                                       to: emissionMs[words[j].start], power: power) {
                            let interval = emissionMs[words[j].start] - emissionMs[first.start]
                            // Use only short restarts or sustained voicing as extra
                            // evidence. A long CTC blank is not itself a pause.
                            let drawnOut = (360...700).contains(interval) && quiet < 120
                            if repeated && ((60...240).contains(interval) || drawnOut) {
                                threshold = -1.5
                            } else if !repeated && first.text != "ហាហា" && drawnOut {
                                threshold = -0.5
                            }
                        }
                        guard gain > threshold else { continue }
                    }
                }
                var start = first.start, end = words[j - 1].end
                if j < words.count && (i == 0 || repeated) {
                    end = words[j].start
                } else if i > 0 && (j == words.count || end < words[j].start) {
                    start = words[i - 1].end
                }
                cuts.append(max(start, cuts.last?.upperBound ?? 0)..<end)
            }
        }
        for scalar in text.unicodeScalars {
            if (0x1780...0x17D3).contains(scalar.value) || scalar.value == 0x17D7 {
                run.unicodeScalars.append(scalar)
            } else {
                flush()
                if scalar != " " && scalar.value != 0x200B {
                    finish()
                    clauseStart = !scalar.properties.isAlphabetic && scalar.properties.numericType == nil
                }
            }
            offset += scalar.utf16.count
        }
        flush()
        finish()
        return cuts
    }
}
