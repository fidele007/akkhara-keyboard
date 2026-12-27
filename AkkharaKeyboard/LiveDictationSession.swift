import Foundation

/// Decoded text, and the characters in it the model was unsure of.
struct Transcript: Equatable {
    var text = ""
    var unsure: [DictationLink.Unsure] = []
    var reviewEvidence: [DictationReviewEvidence] = []
    var emissionMs: [Int] = []
}

/// Live dictation that ends as accurate as recording first and decoding after.
/// Every decode is the whole recording so far at Whisper's full context, the
/// same call the model was scored with. While you speak, a decode starts as soon
/// as none is running and a second of new audio has arrived, so the text is a
/// revisable preview (never queued, so it can't fall behind). Finishing decodes
/// whatever audio the last preview missed. An optional analyzer (a voice
/// activity detector) finds pauses: audio up to a pause is decoded once more
/// as a finished phrase and kept, so later previews only cover the phrase being
/// spoken and stay quick however long you dictate. It also says when the audio
/// holds no speech, so silence is never decoded. Without a pause a recording is
/// cut at 25 s (ponytail: that cut can land mid-word).
@MainActor
final class LiveDictationSession {
    typealias Decoder = ([Float]) async throws -> Transcript
    /// Whether the audio holds speech, and the sample to cut at if a pause follows a finished phrase.
    typealias Analyzer = ([Float]) -> (speech: Bool, cut: Int?)
    private static let previewStep = 16_000
    private static let chunkLimit = 400_000
    private static let minimum = 8_000

    var onText: ((Transcript) -> Void)?
    /// The text of the finished phrases, each time one ends (just before `onText`).
    var onCommitted: ((String) -> Void)?
    var onDecoding: ((Bool) -> Void)?
    var onError: ((Error) -> Void)?
    private let decode: Decoder
    private let analyze: Analyzer?
    private var analyzedAt = 0
    private var hearsSpeech = true
    private static let minimumPhrase = 24_000
    private var committed: Transcript
    private var preview = Transcript()
    private var audio: [Float] = []
    private var decodedSamples = 0
    private var decoding: Task<Void, Never>?
    private var finishing = false
    private var finished = false
    private var cancelled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var recognizedSpeech = false
    /// Keep each finished phrase's audio, for `phrases` (dictation donation).
    var keepsPhrases = false
    private var kept: [(audio: [Float], text: String)] = []
    /// The audio and text of each phrase, in the order joined into the text (the last one is the
    /// phrase being spoken). Empty unless `keepsPhrases`.
    var phrases: [(audio: [Float], text: String)] {
        guard keepsPhrases else { return [] }
        return preview.text.isEmpty ? kept : kept + [(audio, preview.text)]
    }

    init(text: String, analyze: Analyzer? = nil, decode: @escaping Decoder) {
        committed = Transcript(text: text)
        self.analyze = analyze
        self.decode = decode
    }

    func append(_ chunk: [Float]) {
        guard !cancelled, !finishing, !chunk.isEmpty else { return }
        audio.append(contentsOf: chunk)
        pump()
    }

    func finish() async {
        guard !finished, !cancelled else { return }
        finishing = true
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
            pump()
        }
    }

    func cancel() {
        cancelled = true
        decoding?.cancel()
        decoding = nil
        audio.removeAll()
        onDecoding?(false)
        complete()
    }

    private func pump() {
        guard !cancelled, decoding == nil else { return }
        let fresh = audio.count - decodedSamples
        var commit = 0   // samples of finished phrase to decode and keep
        if finishing {
            if let analyze { hearsSpeech = analyze(audio).speech }
            // Only audio the last decode didn't cover (0.2 s is just silence).
            guard fresh >= 3_200, audio.count >= Self.minimum, hearsSpeech else { return complete() }
        } else {
            if let analyze, audio.count - analyzedAt >= 8_000 {
                analyzedAt = audio.count
                let found = analyze(audio)
                hearsSpeech = found.speech
                if let cut = found.cut, cut >= Self.minimumPhrase, cut <= audio.count { commit = cut }
            }
            if commit == 0, audio.count >= Self.chunkLimit { commit = audio.count }
            guard commit > 0 || (hearsSpeech && fresh >= Self.previewStep && audio.count >= Self.previewStep) else { return }
        }
        let snapshot = commit > 0 ? Array(audio.prefix(commit)) : audio
        onDecoding?(true)
        decoding = Task {
            do {
                let result = try await decode(snapshot)
                guard !cancelled, !Task.isCancelled else { return }
                if !result.text.isEmpty { recognizedSpeech = true }
                if commit > 0 {
                    if keepsPhrases, !result.text.isEmpty { kept.append((snapshot, result.text)) }
                    committed = joined(committed, result)
                    preview = Transcript()
                    audio.removeFirst(commit)
                    decodedSamples = 0
                    analyzedAt = 0
                    onCommitted?(committed.text)
                } else {
                    preview = result
                    decodedSamples = snapshot.count
                }
                onText?(joined(committed, preview))
                decoding = nil
                onDecoding?(false)
                pump()
            } catch {
                guard !cancelled, !Task.isCancelled else { return }
                decoding = nil
                onDecoding?(false)
                onError?(error)
                cancel()
            }
        }
    }

    private func joined(_ prefix: Transcript, _ suffix: Transcript) -> Transcript {
        if suffix.text.isEmpty { return prefix }
        if prefix.text.isEmpty { return suffix }
        let shift = (prefix.text as NSString).length + 1
        let moved = suffix.unsure.map { DictationLink.Unsure(range: NSRange(location: $0.range.location + shift, length: $0.range.length), instead: $0.instead) }
        let evidence = suffix.reviewEvidence.map { item in var item = item; item.start += shift; return item }
        return Transcript(text: prefix.text + " " + suffix.text, unsure: prefix.unsure + moved,
                          reviewEvidence: prefix.reviewEvidence + evidence)
    }

    private func complete() {
        finished = true
        let continuations = waiters
        waiters.removeAll()
        continuations.forEach { $0.resume() }
    }
}
