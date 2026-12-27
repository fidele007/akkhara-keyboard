import Foundation

extension Transcript {
    // Only standalone sounds and explicit stage directions. Keep "hmm", "mm-hmm",
    // ordinary words like "laughter", and emphatic repeats like "very very".
    nonisolated private static let distractions: NSRegularExpression = {
        let cue = #"(?:laughter|laughs?|laughing|chuckles?|background noise|noise|music|applause|rires?|bruit|សំណើច|សើច|សំឡេងរំខាន)"#
        let sound = #"(?:u+h+|u+m+|e+u+h+|hm{3,}(?![?])|(?:ha){2,}|(?:hé){2,}|អឺ+|(?:ហា){2,})"#
        let stumble = ["i", "the", "a", "we", "je", "le", "la"]
            .map { #"\#($0)(?=\s+\#($0)(?=[\s,.!?។]|$))"# }.joined(separator: "|")
        let item = #"(?:\[\s*\#(cue)\s*\]|\(\s*\#(cue)\s*\)|\#(sound)|\#(stumble))(?=[\s,.!?…។]|$)"#
        return try! NSRegularExpression(pattern: #"(?i)(?:^|,?\s+)\#(item)(?:[,.?!…។]*\s+\#(item))*"#)
    }()

    /// Run on one new decode, before joining phrases or including user edits.
    nonisolated func cleaned(audio: [Float] = []) -> Transcript {
        var basic = removingSounds()
        let power = basic.emissionMs.isEmpty ? [] : DictationTiming.power(audio)
        let cuts = KhmerTranscriptCleanup.cuts(in: basic.text, emissionMs: basic.emissionMs, power: power)
        basic.emissionMs = [] // Timing is local to this decode, never part of review.
        return basic.removing(cuts)
    }

    nonisolated func removingSounds() -> Transcript {
        let source = text as NSString
        let matches = Self.distractions.matches(in: text, range: NSRange(location: 0, length: source.length))
        return removing(matches.map { match in
            let start = match.range.location
            var end = NSMaxRange(match.range)
            let separators = start == 0 ? " ,.!?…។\t\r\n" : ","
            while end < source.length, let scalar = UnicodeScalar(source.character(at: end)),
                  separators.unicodeScalars.contains(scalar) { end += 1 }
            return start..<end
        })
    }

    nonisolated func removing(_ cuts: [Range<Int>]) -> Transcript {
        guard !cuts.isEmpty else { return self }
        let output = NSMutableString(string: text)
        var spots = unsure
        var times = emissionMs.count == output.length ? emissionMs : []
        // Work backwards so every deletion still uses the decoder's UTF-16 offsets.
        for range in cuts.reversed() {
            let start = range.lowerBound, end = range.upperBound
            let cut = NSRange(range)
            output.deleteCharacters(in: cut)
            if !times.isEmpty { times.removeSubrange(range) }
            spots = spots.compactMap { spot in
                if NSMaxRange(spot.range) <= start { return spot }
                guard spot.range.location >= end else { return nil }
                var shifted = spot
                shifted.range.location -= cut.length
                return shifted
            }
        }
        // Acoustic alternatives describe the entire unedited phrase.
        return Transcript(text: output as String, unsure: spots, emissionMs: times)
    }
}
