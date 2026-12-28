import XCTest
@testable import AkkharaKeyboard

@MainActor
final class LiveDictationTests: XCTestCase {
    func testDonationRetirementPreservesDeletionCode() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        let queue = root.appendingPathComponent("Donations")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        try Data([0]).write(to: queue.appendingPathComponent("pending.wav"))
        defaults.set(true, forKey: "donateDictations")
        defaults.set("pending", forKey: "dictation_inserted")
        defaults.set("speaker1", forKey: "donationSpeaker")
        for _ in 0..<2 { DictationDonation.retire(defaults: defaults, support: root) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: queue.path))
        XCTAssertNil(defaults.object(forKey: "dictation_inserted"))
        XCTAssertFalse(defaults.bool(forKey: "donateDictations"))
        XCTAssertEqual(defaults.string(forKey: "donationSpeaker"), "speaker1")
    }

    func testCleanTranscription() {
        XCTAssertEqual(Transcript(text: "Umm, I think, haha, we should go tomorrow.").cleaned().text, "I think we should go tomorrow.")
        XCTAssertEqual(Transcript(text: "Hmmm... [laughter] (background noise)").cleaned().text, "")
        XCTAssertEqual(Transcript(text: "Hmm, mm-hmm. Hmmm? Very very good. I love laughter.").cleaned().text, "Hmm, mm-hmm. Hmmm? Very very good. I love laughter.")
        XCTAssertEqual(Transcript(text: "Euh, je je pense (rires) que oui.").cleaned().text, "je pense que oui.")
        XCTAssertEqual(Transcript(text: "I I saw the the hummingbird, uh.").cleaned().text, "I saw the hummingbird.")
        XCTAssertEqual(Transcript(text: "Umberto laughed at the noise.").cleaned().text, "Umberto laughed at the noise.")

        let raw = Transcript(text: "🙂 អឺ ទៅ", unsure: [
            .init(range: NSRange(location: 3, length: 2), instead: ""),
            .init(range: NSRange(location: 6, length: 2), instead: "ក")
        ])
        XCTAssertEqual(raw.cleaned(), Transcript(text: "🙂 ទៅ", unsure: [
            .init(range: NSRange(location: 3, length: 2), instead: "ក")
        ]))
    }

    func testKhmerCleanupUsesWholeWordsAndContext() {
        XCTAssertEqual(Transcript(text: "អឺខ្ញុំចង់ទៅផ្សារថ្ងៃនេះ").cleaned().text, "ខ្ញុំចង់ទៅផ្សារថ្ងៃនេះ")
        XCTAssertEqual(Transcript(text: "ខ្ញុំអឺចង់ទៅ").cleaned().text, "ខ្ញុំចង់ទៅ")
        XCTAssertEqual(Transcript(text: "អឺមខ្ញុំចង់ទៅ").cleaned().text, "ខ្ញុំចង់ទៅ")
        XCTAssertEqual(Transcript(text: "អឺមនុស្ស").cleaned().text, "មនុស្ស")
        XCTAssertEqual(Transcript(text: "ហាហាខ្ញុំចង់ទៅ").cleaned().text, "ខ្ញុំចង់ទៅ")
        XCTAssertEqual(Transcript(text: "ខ្ញុំខ្ញុំចង់ទៅ").cleaned().text, "ខ្ញុំចង់ទៅ")
        XCTAssertEqual(Transcript(text: "អឺ ខ្ញុំ ខ្ញុំ ហាហា ទៅ។").cleaned().text, "ខ្ញុំ ទៅ។")
        for text in [
            "ខ្ញុំទៅអឺរ៉ុប",
            "អឺនធឺណិត",
            "ហាហាការ",
            "លោកអ៊ឹម",
            "សម្រាប់ខ្ញុំ ខ្ញុំចង់ទៅ",
            "សូមផ្ញើទីតាំងមកខ្ញុំខ្ញុំនឹងជិះម៉ូតូទៅ",
            "បាទចាសអូអាល្អណាស់ណាស់",
        ] {
            XCTAssertEqual(Transcript(text: text).cleaned().text, text)
        }
        let raw = Transcript(text: "🙂អឺខ្ញុំចង់ទៅ", unsure: [
            .init(range: NSRange(location: 4, length: 5), instead: "ក")
        ])
        XCTAssertEqual(raw.cleaned().unsure.first?.range, NSRange(location: 2, length: 5))
    }

    func testKhmerRestartsCollapseOnlyWhereAClauseBegins() {
        for (text, clean) in [
            ("វា វា វាដូច", "វាដូច"),
            ("វាមានអារម្មណ៍ថាវា វា ខូច", "វាមានអារម្មណ៍ថាវា ខូច"),
            ("ហ្នឹងក៏ខ្ញុំខ្ញុំអត់សូវមានគំនិត", "ហ្នឹងក៏ខ្ញុំអត់សូវមានគំនិត"),
            ("ហើយគាត់គាត់ធ្លាប់សួរ", "ហើយគាត់ធ្លាប់សួរ"),
        ] {
            XCTAssertEqual(Transcript(text: text).cleaned().text, clean)
        }
        for text in [
            "បើខ្ញុំខ្ញុំធ្វើបានប្រាំបី",
            "គាត់ឲ្យយើងជួយបង្រៀនគាត់គាត់ជួយបង្រៀន",
            "អរគុណដល់ម៉ាក់ខ្ញុំ ខ្ញុំអរគុណម៉ាក់",
            "ចំពោះវាវាអត់ដឹងទេ",
            "យើង respect គេ គេចូលចិត្តយើង",
            "គេគេចម៉ោង",
        ] {
            XCTAssertEqual(Transcript(text: text).cleaned().text, text)
        }
    }

    func testKhmerTimingUsesAudioAndFallsBackWithoutAlignment() {
        let voiced = [Float](repeating: 0.1, count: 12_800)
        let paused = [Float](repeating: 0.1, count: 1_600) + [Float](repeating: 0, count: 11_200)
        let text = "ខ្ញុំខ្ញុំចង់ទៅ"
        let times = (0..<text.utf16.count).map { $0 < 5 ? 0 : 600 }
        let raw = Transcript(text: text, emissionMs: times)
        XCTAssertEqual(raw.cleaned(audio: voiced).text, "ខ្ញុំចង់ទៅ")
        XCTAssertEqual(raw.cleaned(audio: paused).text, "ខ្ញុំចង់ទៅ")  // people pause before restarting
        XCTAssertEqual(raw.cleaned().text, "ខ្ញុំចង់ទៅ")
        XCTAssertEqual(Transcript(text: text, emissionMs: [1]).cleaned(audio: paused).text, "ខ្ញុំចង់ទៅ")

        let filler = "អឺគេនិយាយកាត់ទៅវិញ"
        let held = Transcript(text: filler, emissionMs: (0..<filler.utf16.count).map { $0 < 2 ? 0 : 480 })
        XCTAssertEqual(held.cleaned().text, filler)
        XCTAssertEqual(held.cleaned(audio: voiced).text, "គេនិយាយកាត់ទៅវិញ")
        XCTAssertEqual(held.cleaned(audio: paused).text, filler)
    }

    private let second = [Float](repeating: 0.1, count: 16_000)

    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Live transcription did not reach the expected state")
    }

    /// Each decode gets the whole recording so far, and a later one replaces the earlier text.
    func testPreviewsDecodeEverythingSoFarAndReplaceEachOther() async throws {
        var sizes: [Int] = [], text = ""
        let session = LiveDictationSession(text: "") { audio in
            sizes.append(audio.count)
            return Transcript(text: sizes.count == 1 ? "សួស្តី" : "សួស្តីអ្នកទាំងអស់គ្នា")
        }
        session.onText = { text = $0.text }
        session.append(second)
        try await eventually { text == "សួស្តី" }
        session.append(second)
        try await eventually { text == "សួស្តីអ្នកទាំងអស់គ្នា" }
        await session.finish()
        XCTAssertEqual(sizes, [16_000, 32_000])   // finish reuses the last preview: nothing new to decode
        XCTAssertEqual(text, "សួស្តីអ្នកទាំងអស់គ្នា")
    }

    /// Cancelling during a slow final decode (the keyboard's give-up) releases finish() and keeps the preview.
    func testCancelReleasesFinishAndKeepsPreview() async throws {
        var text = "", calls = 0
        let session = LiveDictationSession(text: "") { _ in
            calls += 1
            if calls == 1 { return Transcript(text: "preview") }
            try await Task.sleep(nanoseconds: 60_000_000_000)   // the slow final decode
            return Transcript(text: "final")
        }
        session.onText = { text = $0.text }
        session.append(second)
        try await eventually { text == "preview" }
        session.append(second)
        let finishing = Task { await session.finish() }
        try await Task.sleep(nanoseconds: 100_000_000)
        session.cancel()
        await finishing.value
        XCTAssertEqual(text, "preview")
    }

    /// Audio that arrives while a decode runs is not queued behind it: the next decode covers all of it.
    func testSlowDecodeDoesNotQueueAndNextDecodeCoversAllAudio() async throws {
        var held: CheckedContinuation<Transcript, Never>?
        var sizes: [Int] = [], text = ""
        let session = LiveDictationSession(text: "Existing") { audio in
            sizes.append(audio.count)
            if sizes.count == 1 { return await withCheckedContinuation { held = $0 } }
            return Transcript(text: "all")
        }
        session.onText = { text = $0.text }
        session.append(second)
        try await eventually { held != nil }
        session.append(second); session.append(second)
        held?.resume(returning: Transcript(text: "first"))
        try await eventually { text == "Existing all" }
        await session.finish()
        XCTAssertEqual(sizes, [16_000, 48_000])
        XCTAssertEqual(text, "Existing all")
    }

    func testTooShortRecordingDecodesNothing() async {
        var calls = 0
        let session = LiveDictationSession(text: "") { _ in calls += 1; return Transcript(text: "x") }
        session.append([Float](repeating: 0.1, count: 4_000))
        await session.finish()
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(session.recognizedSpeech)
    }

    /// A pause finishes the phrase before it; the next preview covers only what follows.
    func testPauseCommitsThePhraseAndPreviewsOnlyTheRest() async throws {
        var sizes: [Int] = [], text = "", cutOnce = true
        let session = LiveDictationSession(text: "", analyze: { audio in
            guard cutOnce, audio.count >= 48_000 else { return (true, nil) }
            cutOnce = false
            return (true, 32_000)   // the pause is 2 s in
        }) { audio in
            sizes.append(audio.count)
            return Transcript(text: ["សួស្តី", "ប្រយោគទីមួយ", "ទីពីរ"][sizes.count - 1])
        }
        session.onText = { text = $0.text }
        session.append(second)                       // starts the first preview (16 000)
        session.append(second); session.append(second)   // arrive while it runs
        try await eventually { text == "ប្រយោគទីមួយ ទីពីរ" }
        await session.finish()
        XCTAssertEqual(sizes, [16_000, 32_000, 16_000])   // preview, phrase once, then only the 1 s after it
        XCTAssertEqual(text, "ប្រយោគទីមួយ ទីពីរ")
    }

    func testSilenceIsNeverDecoded() async {
        var calls = 0
        let session = LiveDictationSession(text: "", analyze: { _ in (false, nil) }) { _ in calls += 1; return Transcript(text: "x") }
        session.append([Float](repeating: 0, count: 80_000))
        await session.finish()
        XCTAssertEqual(calls, 0)
    }

    /// Unsure characters keep pointing at their character once a finished phrase is joined before them.
    func testUnsureSpotsFollowTheJoinedText() async throws {
        var heard = Transcript(), cutOnce = true
        let session = LiveDictationSession(text: "", analyze: { audio in
            guard cutOnce, audio.count >= 48_000 else { return (true, nil) }
            cutOnce = false
            return (true, 32_000)
        }) { _ in
            Transcript(text: "ទៅផ្សារ", unsure: [DictationLink.Unsure(range: NSRange(location: 1, length: 1), instead: "")])
        }
        session.onText = { heard = $0 }
        session.append(second)
        session.append(second); session.append(second)
        try await eventually { heard.text == "ទៅផ្សារ ទៅផ្សារ" }
        XCTAssertEqual(heard.unsure.map(\.range.location), [1, 9])
    }

    /// whisper.cpp's byte tokens become characters: one under even odds is unsure, and its runner-up
    /// byte makes the character it nearly wrote; broken bytes and the leading space are dropped.
    func testTranscriptMarksUnsureCharactersWithRunnerUp() {
        // " ថត": ថ is e1 9e 90 (its last byte unsure, runner-up 91 = ទ), ត is e1 9e 8f.
        let tokens: [(bytes: [UInt8], p: Float, runnerUp: [UInt8]?)] = [
            ([0x20], 0.9, nil), ([0xe1, 0x9e], 0.99, nil), ([0x90], 0.4, [0x91]),
            ([0xe1, 0x9e, 0x8f], 0.95, nil), ([0xe1], 0.2, nil),
        ]
        let heard = WhisperContext.transcript(of: tokens)
        XCTAssertEqual(heard.text, "ថត")
        XCTAssertEqual(heard.unsure, [DictationLink.Unsure(range: NSRange(location: 0, length: 1), instead: "ទ")])
    }

    /// Kept for donation, each phrase has the audio decoded for it: the finished phrase, then the one being spoken.
    func testKeptPhrasesPairAudioWithText() async throws {
        var text = "", cutOnce = true
        let session = LiveDictationSession(text: "", analyze: { audio in
            guard cutOnce, audio.count >= 48_000 else { return (true, nil) }
            cutOnce = false
            return (true, 32_000)
        }) { audio in Transcript(text: audio.count == 32_000 ? "មួយ" : "ពីរ") }
        session.keepsPhrases = true
        session.onText = { text = $0.text }
        session.append(second)
        session.append(second); session.append(second)
        try await eventually { text == "មួយ ពីរ" }
        await session.finish()
        XCTAssertEqual(session.phrases.map(\.text), ["មួយ", "ពីរ"])
        XCTAssertEqual(session.phrases.map(\.audio.count), [32_000, 16_000])
        XCTAssertEqual(DictationLink.phrases(of: "មួយ ពីរ", ends: [3, 7]), ["មួយ", "ពីរ"])
        // A fix in review (ពីរ → បី) moves the last end; the keyboard splits the inserted text with it.
        XCTAssertEqual(DictationLink.phrases(of: "មួយ បី", ends: [3, 6]), ["មួយ", "បី"])
    }

    /// Once you've moved on, each inserted phrase is found in the text around the cursor: unchanged,
    /// corrected (a new word typed over a misheard one), or gone / reworded past a third of it.
    func testInsertedPhrasesAreFoundAsEdited() {
        let context = "សួស្តី ខ្ញុំចង់ទៅផ្សារសុវណ្ណា ហើយទិញត្រី។ "
        let found = DictationLink.edited(["ខ្ញុំចង់ទៅផ្សារសុវណ្ណ", "ហើយទិញត្រី", "យើងនឹងជួបគ្នានៅថ្ងៃស្អែក"], in: context)
        XCTAssertEqual(found[0], "ខ្ញុំចង់ទៅផ្សារសុវណ្ណា")   // the name, fixed after inserting
        XCTAssertEqual(found[1], "ហើយទិញត្រី")
        XCTAssertNil(found[2])
    }

    func testReviewCorrectionsSurviveUnavailableHostContext() {
        let phrases = ["តើបងនៅទំនេរទេ", "ខ្ញុំចង់សួរបងរឿងមួយ"]
        XCTAssertEqual(DictationLink.donationPhrases(phrases, fixed: [1], context: nil), ["", phrases[1]])
        XCTAssertEqual(DictationLink.donationPhrases(phrases, fixed: [], context: nil), ["", ""])
        // A field that is available and cleared must not fall back to the review's text.
        XCTAssertEqual(DictationLink.donationPhrases(phrases, fixed: [1], context: ""), ["", ""])
    }

    func testDonationUsesLaterHostCorrectionsAndSkipsUnchangedPhrases() {
        let phrases = ["តើបងនៅទំនេរទេ", "ខ្ញុំចង់សួរបងរឹងមួយ"]
        let corrected = "ខ្ញុំចង់សួរបងរឿងមួយ"
        XCTAssertEqual(DictationLink.donationPhrases(phrases, fixed: [], context: phrases[0] + " " + corrected),
                       ["", corrected])
        XCTAssertEqual(DictationLink.donationPhrases([corrected], fixed: [0], context: corrected), [corrected])
    }

    func testDonatedAudioIsA16kHzWav() {
        let wav = DictationDonation.wav([0, 1, -1])
        XCTAssertEqual(wav.count, 44 + 6)
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(wav.subdata(in: 24..<28).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }, 16_000)
        XCTAssertEqual(wav.subdata(in: 46..<48).withUnsafeBytes { $0.loadUnaligned(as: Int16.self) }, 32_767)
    }
}
